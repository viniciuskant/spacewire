package router_sb_pkg;
  import tb_log_pkg::*;
  import rtr_req_pkg::*;
  import spw_link_pkg::*;
  import spw_pkt_pkg::*;
  import rmap_pkg::*;
  import router_reg_pkg::*;
  import router_cov_pkg::*;

  /// Where a packet sent into the router should go (spec.adoc, "Packet
  /// routing"): out of port out_port with data, or nowhere (discard).
  class rtr_expect;
    int in_port;
    int out_port;       // -1: discarded
    int dest = -1;      // discarded because this port was not in Run (RTR-RTE-012)
    realtime t_pred;    // when it was predicted
    realtime t_in;      // when its EOP/EEP went into the router
    bit [7:0] data[$];  // as it should come out
    bit [7:0] sent[$];  // as it went in
    bit eep;
    bit cut_ok;         // its source dropped: any prefix ended by an EEP also matches
    bit optional;       // a link changed state while it was in flight: it may never come out
    hdr_kind_e kind;
    string id;          // requirement the outcome checks
    string deps[$];     // pending requirements it also needs (rtr_reqs::chk_dep)
    string what;

    function string str();
      string s = $sformatf("%s: port %0d -> ", what, in_port);
      s = {s, (out_port < 0) ? "discard" : $sformatf("port %0d", out_port)};
      s = {s, $sformatf(", %0d bytes, %s", data.size(), eep ? "EEP" : "EOP")};
      if (cut_ok) s = {s, " or cut short by an EEP"};
      if (optional) s = {s, " (optional)"};
      return s;
    endfunction

    // its check needs a requirement the RTL does not meet yet: it may never
    // come out, which is reported as an XFAIL
    function bit blocked();
      foreach (deps[i])
        if (rtr_reqs::pending.exists(deps[i])) return 1;
      return 0;
    endfunction

    function bit accepts(spw_packet p);
      int n = p.data.size();
      if (p.data == data && p.eep == eep) return 1;
      if (!cut_ok || !p.eep || n > data.size()) return 0;
      return n == 0 || p.data == data[0:n-1];
    endfunction
  endclass

  /// A time-code that should come out of one port
  class rtr_tc_expect;
    bit [7:0] value;
    bit optional;
    string deps[$];
  endclass

  /// Checks every packet and time-code a partner sends into the router
  /// against where the spec says it goes.
  ///
  /// A packet is predicted when its EOP/EEP is on the wire into the DUT,
  /// from its header, the routing table in the register model and the link
  /// state of the destination. Expected packets wait in one queue per
  /// (input, output) pair. A packet out of port q must match one of the
  /// queues to q: packets from one input keep their order (RTR-RTE-022),
  /// packets from different inputs may come in any order. A packet that
  /// mixes two packets (RTR-RTE-023) or loses or repeats N-Chars
  /// (RTR-RTE-021) matches nothing.
  ///
  /// Link drops (random tests drop links at any time):
  ///  - the start of a packet whose source dropped (on_partial) is expected
  ///    at its destination, possibly cut shorter, ended by an EEP (RTR-RTE-014)
  ///  - a packet whose destination changes state between its header and
  ///    the time it is out may come out whole, cut, or not at all: cut is
  ///    the part already in the destination's TX FIFO, behind the packet
  ///    the codec was sending, then the EEP of RTR-RTE-013, once the link
  ///    is back (RTR-RTE-012, RTR-RTE-013)
  ///  - a packet whose source drops just after its EOP may come out cut:
  ///    the receiver only trusts a character once the next one's parity
  ///    checks, so a fault right after the EOP can turn it into an EEP
  /// Optional packets that never come out are skipped over in their queue.
  /// Tests that need an exact outcome keep the links steady.
  ///
  /// Time-codes follow the router's register (RTR-TC-002 to 005): a valid
  /// one is expected once out of every port in Run but its source, while
  /// TC_EN = 1. Sources are one at a time: a model in arrival order cannot
  /// tell which of two time-codes in the same cycle the router took.
  ///
  /// Not checked here: packets to port 0 (the RMAP target, checked by
  /// rmap_master) and RMAP replies out of the DUT (rmap_master::is_reply).
  class router_scoreboard extends spw_pkt_listener;
    int n_ports;
    router_reg_model regs;
    rmap_master rmap;
    spw_port port[];
    virtual router_probe_if probe;
    router_cov cov;

    // how long before a packet's first character a link change still counts
    realtime link_margin = 1us;
    // A packet predicted as discarded because its destination was down may
    // still come out, if the link came back before the router got to its
    // header (the input was busy with an earlier packet). Only for tests
    // that drop links at random: directed tests check RTR-RTE-012 exactly.
    bit late_routing_ok;
    // An output that matches nothing waits this long for its prediction: a
    // packet cut by a link drop can come out (ended by the router's EEP)
    // before the monitor of its input reports what went in
    realtime hold_time = 5us;
    // a source drop this soon after a packet's EOP can still cut it
    realtime source_margin = 3us;

    int unsigned n_delivered, n_discarded, n_lost;
    int delivered_from[int][$]; // per output port, the input of each packet delivered

    bit [5:0] tc_reg;            // the router's time-code register, as the model has it
    bit tc_diverged;             // a code with control flags went in (RTR-TC-007 pending)

    protected rtr_expect exp_q[int][$];  // key in_port * 64 + out_port
    protected rtr_expect discards[$];    // passed when nothing came out by the end
    protected int unsigned skip[int];    // per input: packets the test predicts itself
    protected realtime t_change[int];    // per port: last time its link changed state, either end
    protected rtr_tc_expect tc_exp[int][$];
    protected bit [7:0] tc_flagged[$];   // codes with control flags that went in
    protected spw_packet held[$];        // outputs waiting for their prediction
    // the last packets into the router and what was predicted for them,
    // to tell where an output that matches nothing came from
    protected spw_packet hist_in[$];
    protected rtr_expect hist_exp[$];
    int unsigned hist_max = 4000;

    function new(int n_ports, router_reg_model regs, rmap_master rmap, spw_port port[],
                 virtual router_probe_if probe, router_cov cov);
      this.n_ports = n_ports;
      this.regs = regs;
      this.rmap = rmap;
      this.port = port;
      this.probe = probe;
      this.cov = cov;
      for (int q = 1; q <= n_ports; q++) t_change[q] = -1s;
    endfunction

    task run();
      for (int q = 1; q <= n_ports; q++) begin
        automatic int qq = q;
        fork
          watch_link(qq);
        join_none
      end
      fork
        expire_held();
      join_none
    endtask

    virtual function void on_packet(spw_packet p);
      if (p.from_dut) check_out(p);
      else predict(p, 0);
    endfunction

    virtual function void on_partial(spw_packet p);
      if (!p.from_dut) predict(p, 1); // what reached the DUT before its link dropped
    endfunction

    virtual function void on_timecode(spw_timecode t);
      if (t.from_dut) check_tc(t);
      else predict_tc(t);
    endfunction

    /// Port q is in Run at both ends; port 0 always is (RTR-RTE-016)
    function bit dest_up(int q);
      if (q == 0) return 1;
      return port[q].partner.link_is_up() && probe.link_run[q] === 1;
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

    /// Nothing that must come out is still on its way
    function bit drained();
      foreach (exp_q[k])
        foreach (exp_q[k][i])
          if (!exp_q[k][i].optional) return 0;
      foreach (tc_exp[q])
        foreach (tc_exp[q][i])
          if (!tc_exp[q][i].optional) return 0;
      return 1;
    endfunction

    task wait_drained(realtime tmo);
      realtime t_end = $realtime + tmo;
      while (!drained() && $realtime < t_end) #1us;
    endtask

    /// End of test: whatever never came out was lost, the discards held
    function void final_checks();
      while (held.size() > 0) unmatched(held.pop_front());
      foreach (exp_q[k])
        foreach (exp_q[k][i]) begin
          rtr_expect e = exp_q[k][i];
          if (e.optional) lost(e);
          else void'(rtr_reqs::chk_dep(e.id, e.deps, 0, {e.str(), ": never came out"}));
        end
      foreach (discards[i]) begin
        void'(rtr_reqs::chk_dep(discards[i].id, discards[i].deps, 1, {discards[i].str(), ": nothing came out"}));
        cov.cg_outcome.sample(discards[i].kind, OUT_DISCARDED);
      end
      foreach (tc_exp[q])
        foreach (tc_exp[q][i])
          if (!tc_exp[q][i].optional)
            void'(rtr_reqs::chk_dep("RTR-TC-004", tc_exp[q][i].deps, 0,
              $sformatf("time-code %02h never came out of port %0d", tc_exp[q][i].value, q)));
      tb_log::info("SB", $sformatf("%0d packets delivered, %0d discarded, %0d lost to link changes",
                                   n_delivered, n_discarded, n_lost), LOG_LOW);
    endfunction

    // ------------------------------------------------------------- links

    // A link change makes what is on its way to that port optional; a
    // drop may also cut it (RTR-RTE-013), and cut what came in from that
    // port just before
    protected task watch_link(int q);
      bit up = dest_up(q);
      forever begin
        @(probe.link_run or port[q].partner.link_up_ev or port[q].partner.link_down_ev);
        #0; // the partner's state follows its events in the same step
        if (dest_up(q) == up) continue;
        up = dest_up(q);
        t_change[q] = $realtime;
        if (!up) begin
          foreach (exp_q[k])
            foreach (exp_q[k][i]) begin
              if (k % 64 == q) begin
                exp_q[k][i].optional = 1;
                exp_q[k][i].cut_ok = 1;
              end
              else if (k / 64 == q && exp_q[k][i].t_in > $realtime - source_margin) begin
                exp_q[k][i].cut_ok = 1;
              end
            end
          if (tc_exp.exists(q))
            foreach (tc_exp[q][i]) tc_exp[q][i].optional = 1;
        end
      end
    endtask

    // q's link changed state since t (before a packet's first character)
    protected function bit changed_since(int q, realtime t);
      return q != 0 && t_change[q] >= t - link_margin;
    endfunction

    // ---------------------------------------------------------- predict

    protected function void predict(spw_packet p, bit partial);
      rtr_expect e = new();
      bit [7:0] h;
      if (!partial && skip.exists(p.port) && skip[p.port] > 0) begin
        skip[p.port]--;
        return;
      end
      if (partial && p.data.size() == 0) return;
      e.in_port = p.port;
      e.sent = p.data;
      e.eep = p.eep;
      e.cut_ok = partial;
      e.out_port = -1;
      e.t_in = p.t_end;
      hist_in.push_back(p);
      hist_exp.push_back(e);
      if (hist_in.size() > hist_max) begin
        void'(hist_in.pop_front());
        void'(hist_exp.pop_front());
      end

      // RTR-RTE-015: an end marker alone is not a packet
      if (p.data.size() == 0) begin
        e.id = "RTR-RTE-015";
        e.what = "EOP/EEP with no packet";
        e.kind = HDR_EMPTY;
        cov.cg_packet.sample(e.kind, 0, p.eep);
        add_discard(e);
        return;
      end

      h = p.data[0];
      e.data = p.data[1:$]; // header deleted, except logical with DELETE_HDR = 0
      if (h <= n_ports) begin
        e.id = "RTR-RTE-001";
        e.what = $sformatf("path address %0d", h);
        e.out_port = h;
        e.kind = (h == 0) ? HDR_PATH_CFG : (h == p.port) ? HDR_PATH_SELF : HDR_PATH;
      end
      else if (h < 32 || h == 255) begin
        e.id = "RTR-RTE-010";
        e.what = $sformatf("invalid address %0d", h);
        e.kind = (h == 255) ? HDR_255 : HDR_PATH_INVALID;
      end
      else begin
        bit [31:0] entry = regs.table_[h];
        e.what = $sformatf("logical address %02h, entry %08h", h, entry);
        // the entry format (VALID, DELETE_HDR, port 0) is pending as a whole
        e.deps.push_back("RTR-REG-021");
        if (!entry[31]) begin
          e.id = "RTR-RTE-010";
          e.kind = HDR_LOGICAL_INVALID;
        end
        else begin
          e.id = "RTR-RTE-002";
          e.out_port = entry[4:0];
          if (entry[8]) e.deps.push_back("RTR-RTE-004");
          else e.data = p.data;
          if (e.out_port == 0) e.deps.push_back("RTR-RTE-003");
          e.kind = (e.out_port == 0) ? HDR_LOGICAL_CFG : entry[8] ? HDR_LOGICAL_DEL : HDR_LOGICAL_KEEP;
        end
      end
      if (partial) begin
        e.id = "RTR-RTE-014";
        e.what = {e.what, ", source dropped"};
        e.optional = p.data.size() == 1; // the header alone may not have made it in
      end
      else begin
        cov.cg_packet.sample(e.kind, p.data.size() - 1, p.eep);
      end

      if (e.out_port == 0) return; // to the RMAP target: rmap_master checks the reply
      if (e.out_port < 0) begin
        add_discard(e);
        return;
      end

      cov.cg_route.sample(e.in_port, e.out_port);
      // the source dropped around its EOP (RTR-RTE-014)
      if (p.port != 0 && t_change[p.port] >= p.t_end - source_margin) e.cut_ok = 1;
      if (changed_since(e.out_port, p.t_start)) begin
        e.optional = 1;
        e.cut_ok = 1;
        e.what = {e.what, $sformatf(", port %0d link changed on the way", e.out_port)};
      end
      else if (!dest_up(e.out_port)) begin
        e.id = "RTR-RTE-012";
        e.what = {e.what, $sformatf(", port %0d not in Run", e.out_port)};
        e.dest = e.out_port;
        e.out_port = -1;
        add_discard(e);
        return;
      end

      if (e.out_port == e.in_port && !partial) e.id = "RTR-RTE-006";
      tb_log::info("SB", {"expect ", e.str()}, LOG_HIGH);
      exp_q[key(e.in_port, e.out_port)].push_back(e);
      for (int i = held.size() - 1; i >= 0; i--)
        if (held[i].port == e.out_port && try_match(held[i])) held.delete(i);
    endfunction

    protected function void add_discard(rtr_expect e);
      e.t_pred = $realtime;
      tb_log::info("SB", {"expect ", e.str()}, LOG_HIGH);
      discards.push_back(e);
      n_discarded++;
    endfunction

    // ------------------------------------------------------------ check

    protected function void check_out(spw_packet p);
      if (rmap.is_reply(p)) return;
      // the end of a packet cut by this port's own link going down: the
      // router ended it with an EEP just before the link stopped
      if (p.eep && probe.link_run[p.port] !== 1) begin
        tb_log::info("SB", {"cut by its own link going down: ", p.str()}, LOG_MEDIUM);
        return;
      end
      if (!try_match(p)) held.push_back(p);
    endfunction

    // Matches p with what is expected out of its port; 0 if nothing does yet
    protected function bit try_match(spw_packet p);
      int q = p.port;
      int keys[$];
      foreach (exp_q[k])
        if (k % 64 == q && exp_q[k].size() > 0) keys.push_back(k);

      // the first packet of each queue, or a later one when those before it
      // may not come out: optional (lost to a link change) or blocked by a
      // pending requirement (XFAIL)
      foreach (keys[i])
        foreach (exp_q[keys[i]][j]) begin
          rtr_expect e = exp_q[keys[i]][j];
          if (e.accepts(p)) begin
            for (int n = 0; n < j; n++) begin
              rtr_expect skipped = exp_q[keys[i]].pop_front();
              if (skipped.optional) lost(skipped);
              else void'(rtr_reqs::chk_dep(skipped.id, skipped.deps, 0,
                                           {skipped.str(), ": never came out, a later packet did"}));
            end
            void'(exp_q[keys[i]].pop_front());
            n_delivered++;
            delivered_from[q].push_back(e.in_port);
            cov.cg_outcome.sample(e.kind, (p.data == e.data && p.eep == e.eep) ? OUT_DELIVERED : OUT_CUT);
            void'(rtr_reqs::chk_dep(e.id, e.deps, 1, {e.str(), ": delivered"}));
            return 1;
          end
          if (!e.optional && !e.blocked()) break;
        end

      // discarded because its destination was down, but the link came back
      // before the router got to its header (it waited behind another packet)
      foreach (discards[i])
        if (late_routing_ok && discards[i].dest == q && t_change[q] > discards[i].t_pred &&
            p.data == discards[i].data && p.eep == discards[i].eep) begin
          tb_log::info("SB", {discards[i].str(), ": came out, its destination was back before its header was routed"},
                       LOG_MEDIUM);
          discards.delete(i);
          n_delivered++;
          return 1;
        end
      return 0;
    endfunction

    // p waited hold_time and still matches nothing
    protected function void unmatched(spw_packet p);
      int q = p.port;
      int keys[$];
      if (try_match(p)) return;
      foreach (exp_q[k])
        if (k % 64 == q && exp_q[k].size() > 0) keys.push_back(k);

      // it matches a packet behind one that should have come out first:
      // that one failed (or the order is wrong, RTR-RTE-022); report it
      // and go on, so that one bad packet does not block its whole queue
      foreach (keys[i])
        foreach (exp_q[keys[i]][j])
          if (exp_q[keys[i]][j].accepts(p)) begin
            rtr_expect e = exp_q[keys[i]][j];
            for (int n = 0; n < j; n++) begin
              rtr_expect skipped = exp_q[keys[i]].pop_front();
              if (skipped.optional) lost(skipped);
              else void'(rtr_reqs::chk_dep(skipped.id, skipped.deps, 0,
                {skipped.str(), $sformatf(": did not come out, the next one did (%s)", p.str())}));
            end
            void'(exp_q[keys[i]].pop_front());
            n_delivered++;
            delivered_from[q].push_back(e.in_port);
            cov.cg_outcome.sample(e.kind, (p.data == e.data && p.eep == e.eep) ? OUT_DELIVERED : OUT_CUT);
            void'(rtr_reqs::chk_dep(e.id, e.deps, 1, {e.str(), ": delivered"}));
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

      // only one packet could be on its way out of q: it came out wrong
      if (keys.size() == 1) begin
        rtr_expect e = exp_q[keys[0]].pop_front();
        void'(rtr_reqs::chk_dep(e.id, e.deps, 0, {e.str(), ": came out as ", p.str()}));
        return;
      end

      tb_log::error("SB", $sformatf("packet matches nothing on its way out of port %0d (%0d candidates): %s%s",
                                    q, keys.size(), p.str(), origin(p)));
    endfunction

    // Where p's bytes went into the router, and what was predicted for them.
    // An output longer than its input whose tail is the start of the next
    // packet from the same port means an EOP/EEP was lost between them. An
    // output that starts inside an input packet is the rest of a packet
    // that should have been discarded (RTR-PORT-022, RTR-RTE-013).
    protected function string origin(spw_packet p);
      int n = p.data.size();
      int need = (n < 4) ? n : 4; // bytes that must agree for a match
      if (n == 0) return "\n    no bytes to trace";
      for (int i = hist_in.size() - 1; i >= 0; i--) begin
        bit [7:0] d[$] = hist_in[i].data;
        for (int o = 0; o <= 1; o++) begin // header kept or deleted
          int m = d.size() - o;
          string s;
          if (m < need) continue;
          if (m > n) m = n;
          if (p.data[0:m-1] != d[o:o+m-1]) continue;
          s = $sformatf("\n    it went in as %s at %0t\n    predicted: %s",
                        hist_in[i].str(), hist_in[i].t_end, hist_exp[i].str());
          if (n > d.size() - o) begin
            bit [7:0] rest[$] = p.data[d.size()-o:$];
            for (int j = i + 1; j < hist_in.size(); j++)
              if (hist_in[j].port == hist_in[i].port) begin
                int r = (rest.size() < hist_in[j].data.size()) ? rest.size() : hist_in[j].data.size();
                if (r > 0 && rest[0:r-1] == hist_in[j].data[0:r-1])
                  s = {s, $sformatf("\n    then %0d bytes of the next packet from port %0d, header included: %s at %0t",
                                    rest.size(), hist_in[j].port, hist_in[j].str(), hist_in[j].t_end),
                          "\n    -> the two came out as one packet: the EOP/EEP between them was lost"};
                break;
              end
          end
          return s;
        end
      end
      // the rest of a packet: its first bytes somewhere inside an input packet
      for (int i = hist_in.size() - 1; i >= 0; i--) begin
        bit [7:0] d[$] = hist_in[i].data;
        for (int at = 2; at + need <= d.size(); at++)
          if (d[at:at+need-1] == p.data[0:need-1]) begin
            int m = (d.size() - at < n) ? d.size() - at : n;
            return $sformatf({"\n    it is the rest of %s at %0t, from byte %0d (%0d of %0d bytes agree%s)",
                              "\n    predicted: %s"},
                             hist_in[i].str(), hist_in[i].t_end, at, m, n,
                             (p.data[0:m-1] == d[at:at+m-1]) ? "" : ", but not all of them",
                             hist_exp[i].str());
          end
      end
      return "\n    these bytes are not in any packet that went into the router";
    endfunction

    // outputs that waited hold_time for a prediction in vain
    protected task expire_held();
      forever begin
        #1us;
        while (held.size() > 0 && $realtime - held[0].t_end > hold_time) unmatched(held.pop_front());
      end
    endtask

    protected function void lost(rtr_expect e);
      n_lost++;
      cov.cg_outcome.sample(e.kind, OUT_LOST);
      tb_log::info("SB", {"lost to a link change: ", e.str()}, LOG_MEDIUM);
    endfunction

    protected function int key(int in_port, int out_port);
      return in_port * 64 + out_port;
    endfunction

    // -------------------------------------------------------- time-codes

    protected function void predict_tc(spw_timecode t);
      bit [7:0] v = t.value;
      bit valid;
      // the router only takes time-codes on a link in Run
      if (!dest_up(t.port)) begin
        tb_log::info("SB", $sformatf("time-code %02h into port %0d, not in Run: ignored", v, t.port), LOG_MEDIUM);
        return;
      end
      if (v[7:6] != 2'b00) begin
        // RTR-TC-007: ignored by the router; today's RTL takes it, so the
        // model's register and the router's may differ from here on
        tc_flagged.push_back(v);
        tc_diverged = 1;
        return;
      end
      valid = v[5:0] == 6'(tc_reg + 1);
      tc_reg = v[5:0];
      cov.cg_tc.sample(!valid ? TC_INVALID : regs.tc_en ? TC_VALID : TC_DISABLED);
      if (!valid || !regs.tc_en) return;

      for (int q = 1; q <= n_ports; q++) begin
        rtr_tc_expect e;
        if (q == t.port || !dest_up(q)) continue;
        e = new();
        e.value = v;
        e.optional = changed_since(q, $realtime);
        if (tc_diverged) e.deps.push_back("RTR-TC-007");
        tc_exp[q].push_back(e);
      end
    endfunction

    // Matches t with the time-codes expected out of its port, in order.
    // The ones it overtakes did not come out: an error unless optional, so
    // that one time-code the router did not forward costs one error, not
    // one for every time-code after it.
    protected function void check_tc(spw_timecode t);
      int q = t.port;
      string deps[$];
      if (tc_exp.exists(q))
        foreach (tc_exp[q][i])
          if (tc_exp[q][i].value == t.value) begin
            for (int n = 0; n < i; n++) begin
              rtr_tc_expect skipped = tc_exp[q].pop_front();
              if (!skipped.optional)
                void'(rtr_reqs::chk_dep("RTR-TC-004", skipped.deps, 0,
                  $sformatf("time-code %02h did not come out of port %0d, %02h after it did",
                            skipped.value, q, t.value)));
            end
            void'(rtr_reqs::chk_dep("RTR-TC-004", tc_exp[q][0].deps, 1,
              $sformatf("time-code %02h out of port %0d", t.value, q)));
            void'(tc_exp[q].pop_front());
            return;
          end
      // the link is just coming up: the router saw it in Run before the
      // model did
      if (!dest_up(q) || t_change[q] > $realtime - 2us) begin
        tb_log::info("SB", $sformatf("time-code %02h out of port %0d while its link came up", t.value, q), LOG_MEDIUM);
        return;
      end
      if (tc_diverged) deps.push_back("RTR-TC-007");
      void'(rtr_reqs::chk_dep("RTR-TC-005", deps, 0,
        $sformatf("time-code %02h out of port %0d was not expected (register %0d, TC_EN %0d)",
                  t.value, q, tc_reg, regs.tc_en)));
    endfunction
  endclass

endpackage
