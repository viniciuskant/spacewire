package router_sb_pkg;
  import tb_log_pkg::*;
  import rtr_req_pkg::*;
  import spw_link_pkg::*;
  import spw_pkt_pkg::*;
  import rmap_pkg::*;
  import router_reg_pkg::*;

  /// Where a packet sent into the router should go (spec.adoc, "Packet
  /// routing"): out of port out_port with data, or nowhere (discard).
  class rtr_expect;
    int in_port;
    int out_port;     // -1: discarded
    bit [7:0] data[$];  // as it should come out
    bit [7:0] sent[$];  // as it went in
    bit eep;
    bit cut_ok;       // a link dropped in the middle: any prefix ended by an EEP also matches
    string id;        // requirement the outcome checks
    string deps[$];   // pending requirements it also needs (rtr_reqs::chk_dep)
    string what;

    function string str();
      string s = $sformatf("%s: port %0d -> ", what, in_port);
      s = {s, (out_port < 0) ? "discard" : $sformatf("port %0d", out_port)};
      s = {s, $sformatf(", %0d bytes, %s", data.size(), eep ? "EEP" : "EOP")};
      if (cut_ok) s = {s, " or cut short by an EEP"};
      return s;
    endfunction

    function bit accepts(spw_packet p);
      int n = p.data.size();
      if (p.data == data && p.eep == eep) return 1;
      if (!cut_ok || !p.eep || n > data.size()) return 0;
      return n == 0 || p.data == data[0:n-1];
    endfunction
  endclass

  /// Checks every packet a partner sends into the router against where the
  /// spec says it goes.
  ///
  /// A packet is predicted when its EOP/EEP is on the wire into the DUT,
  /// from its header, the routing table in the register model and the link
  /// state of the destination at that time. Tests keep the table and the
  /// links steady while packets are in flight.
  ///
  /// Expected packets wait in one queue per (input, output) pair. A packet
  /// out of port q must match the head of one of the queues to q: packets
  /// from one input keep their order (RTR-RTE-022), packets from different
  /// inputs may come in any order. A packet that mixes two packets
  /// (RTR-RTE-023) or loses or repeats N-Chars (RTR-RTE-021) matches
  /// nothing.
  ///
  /// A packet that loses its link before its EOP is not seen by the packet
  /// monitor, so tests that drop links add what they expect themselves
  /// (expect_packet()).
  ///
  /// Not checked here: packets to port 0 (the RMAP target, checked by
  /// rmap_master) and RMAP replies out of the DUT (rmap_master::is_reply).
  class router_scoreboard extends spw_pkt_listener;
    int n_ports;
    router_reg_model regs;
    rmap_master rmap;
    spw_port port[];
    virtual router_probe_if probe;

    int unsigned n_delivered, n_discarded;
    int delivered_from[int][$]; // per output port, the input of each packet delivered

    protected rtr_expect exp_q[int][$];  // key in_port * 64 + out_port
    protected rtr_expect discards[$];    // passed when nothing came out by the end
    protected int unsigned skip[int];    // per input: packets the test predicts itself

    function new(int n_ports, router_reg_model regs, rmap_master rmap, spw_port port[],
                 virtual router_probe_if probe);
      this.n_ports = n_ports;
      this.regs = regs;
      this.rmap = rmap;
      this.port = port;
      this.probe = probe;
    endfunction

    virtual function void on_packet(spw_packet p);
      if (p.from_dut) check_out(p);
      else predict(p);
    endfunction

    /// Adds what a test expects from a packet the monitors cannot predict
    function void expect_packet(rtr_expect e);
      tb_log::info("SB", {"expect ", e.str()}, LOG_HIGH);
      if (e.out_port < 0) add_discard(e);
      else exp_q[key(e.in_port, e.out_port)].push_back(e);
    endfunction

    /// The next packet into port p is not predicted: the test adds what it
    /// expects with expect_packet(), e.g. when its destination drops and
    /// comes back before the packet's EOP
    function void skip_next(int p);
      if (!skip.exists(p)) skip[p] = 0;
      skip[p]++;
    endfunction

    /// Port q is in Run at both ends; port 0 always is (RTR-RTE-016)
    function bit dest_up(int q);
      if (q == 0) return 1;
      return port[q].partner.link_is_up() && probe.link_run[q] === 1;
    endfunction

    /// Nothing expected is still on its way
    function bit drained();
      foreach (exp_q[k])
        if (exp_q[k].size() > 0) return 0;
      return 1;
    endfunction

    task wait_drained(realtime tmo);
      realtime t_end = $realtime + tmo;
      while (!drained() && $realtime < t_end) #1us;
    endtask

    /// End of test: whatever never came out was lost, the discards held
    function void final_checks();
      foreach (exp_q[k])
        foreach (exp_q[k][i])
          void'(rtr_reqs::chk_dep(exp_q[k][i].id, exp_q[k][i].deps, 0, {exp_q[k][i].str(), ": never came out"}));
      foreach (discards[i])
        void'(rtr_reqs::chk_dep(discards[i].id, discards[i].deps, 1, {discards[i].str(), ": nothing came out"}));
      tb_log::info("SB", $sformatf("%0d packets delivered, %0d discarded", n_delivered, n_discarded), LOG_LOW);
    endfunction

    // ---------------------------------------------------------- predict

    protected function void predict(spw_packet p);
      rtr_expect e = new();
      bit [7:0] h;
      if (skip.exists(p.port) && skip[p.port] > 0) begin
        skip[p.port]--;
        return;
      end
      e.in_port = p.port;
      e.sent = p.data;
      e.eep = p.eep;
      e.out_port = -1;

      // RTR-RTE-015: an end marker alone is not a packet
      if (p.data.size() == 0) begin
        e.id = "RTR-RTE-015";
        e.what = "EOP/EEP with no packet";
        add_discard(e);
        return;
      end

      h = p.data[0];
      e.data = p.data[1:$]; // header deleted, except logical with DELETE_HDR = 0
      if (h <= n_ports) begin
        e.id = "RTR-RTE-001";
        e.what = $sformatf("path address %0d", h);
        e.out_port = h;
      end
      else if (h < 32 || h == 255) begin
        e.id = "RTR-RTE-010";
        e.what = $sformatf("invalid address %0d", h);
        add_discard(e);
        return;
      end
      else begin
        bit [31:0] entry = regs.table_[h];
        e.what = $sformatf("logical address %02h, entry %08h", h, entry);
        // the entry format (VALID, DELETE_HDR, port 0) is pending as a whole
        e.deps.push_back("RTR-REG-021");
        if (!entry[31]) begin
          e.id = "RTR-RTE-010";
          add_discard(e);
          return;
        end
        e.id = "RTR-RTE-002";
        e.out_port = entry[4:0];
        if (entry[8]) e.deps.push_back("RTR-RTE-004");
        else e.data = p.data;
        if (e.out_port == 0) e.deps.push_back("RTR-RTE-003");
      end

      if (e.out_port == 0) return; // to the RMAP target: rmap_master checks the reply

      if (!dest_up(e.out_port)) begin
        e.id = "RTR-RTE-012";
        e.what = {e.what, $sformatf(", port %0d not in Run", e.out_port)};
        e.out_port = -1;
        add_discard(e);
        return;
      end

      if (e.out_port == e.in_port) e.id = "RTR-RTE-006";
      tb_log::info("SB", {"expect ", e.str()}, LOG_HIGH);
      exp_q[key(e.in_port, e.out_port)].push_back(e);
    endfunction

    protected function void add_discard(rtr_expect e);
      tb_log::info("SB", {"expect ", e.str()}, LOG_HIGH);
      discards.push_back(e);
      n_discarded++;
    endfunction

    // ------------------------------------------------------------ check

    protected function void check_out(spw_packet p);
      int q = p.port;
      int keys[$];
      if (rmap.is_reply(p)) return;

      foreach (exp_q[k])
        if (k % 64 == q && exp_q[k].size() > 0) keys.push_back(k);

      foreach (keys[i]) begin
        rtr_expect e = exp_q[keys[i]][0];
        if (e.accepts(p)) begin
          void'(exp_q[keys[i]].pop_front());
          n_delivered++;
          delivered_from[q].push_back(e.in_port);
          void'(rtr_reqs::chk_dep(e.id, e.deps, 1, {e.str(), ": delivered"}));
          return;
        end
      end

      // only one packet could be on its way out of q: it came out wrong
      if (keys.size() == 1) begin
        rtr_expect e = exp_q[keys[0]].pop_front();
        void'(rtr_reqs::chk_dep(e.id, e.deps, 0, {e.str(), ": came out as ", p.str()}));
        return;
      end

      // a discarded packet that came out after all, with or without its header
      foreach (discards[i])
        if (discards[i].sent.size() > 0 && (p.data == discards[i].sent || p.data == discards[i].sent[1:$])) begin
          void'(rtr_reqs::chk_dep(discards[i].id, discards[i].deps, 0,
                                  {discards[i].str(), ": came out as ", p.str()}));
          discards.delete(i);
          return;
        end
      tb_log::error("SB", $sformatf("packet matches nothing on its way out of port %0d (%0d candidates): %s",
                                    q, keys.size(), p.str()));
    endfunction

    protected function int key(int in_port, int out_port);
      return in_port * 64 + out_port;
    endfunction
  endclass

endpackage
