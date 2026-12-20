package router_tests_pkg;
  import tb_log_pkg::*;
  import rtr_req_pkg::*;
  import router_env_pkg::*;
  import rmap_pkg::*;
  import router_reg_pkg::*;
  import router_sb_pkg::*;
  import router_cov_pkg::*;
  import spw_defines_pkg::*;
  import spw_link_pkg::*;
  import spw_pkt_pkg::*;

  /// Base of every router test. router_top builds the env, creates the test
  /// with create_test(), runs body() under a watchdog of test_timeout, then
  /// the final checks.
  virtual class router_base_test;
    string name;
    router_env env;
    virtual router_probe_if probe;
    int n_ports;
    rmap_master rmap;
    router_reg_model regs;

    // a hung test fails instead of running forever
    realtime test_timeout = 10ms;

    function new(router_env env, string name);
      this.env = env;
      this.name = name;
      probe = env.probe;
      n_ports = env.n_ports;
      rmap = env.rmap;
      regs = env.regs;
    endfunction

    pure virtual task body();

    // Waits for reset and for every link to reach Run
    protected task bring_up(realtime tmo = 100us);
      bit ok;
      realtime t_reset;
      wait_reset_done(t_reset);
      wait_links_up(tmo, ok);
      if (!ok) tb_log::fatal(name, $sformatf("links not up %0t after reset:%s", tmo, links_down()));
      sync_links();
    endtask

    // the register model's live link state
    protected function void sync_links();
      for (int p = 1; p <= n_ports; p++) regs.link_run[p] = link_up(p);
    endfunction

    // A status check. No reply at all is RTR-CFG-030.
    protected function bit chk_status(string id, int got, int exp, string what);
      return rtr_reqs::chk((got == -1) ? "RTR-CFG-030" : id, got == exp,
                           (got == -1) ? $sformatf("%s: no reply", what)
                                       : $sformatf("%s: status %0d, expected %0d", what, got, exp));
    endfunction

    // Compares a word read from the router with the register model
    protected function bit check_word(int unsigned word, bit [31:0] got, string what = "");
      bit [31:0] exp, mask;
      string id;
      bit ok;
      string msg;
      sync_links();
      regs.predict(word, exp, mask, id);
      ok = (got & mask) == (exp & mask);
      msg = $sformatf("word %03h%s: read %08h, expected %08h (mask %08h)", word, what, got, exp, mask);
      // a table entry never written: RTR-RST-004 and the entry's own reset value
      if (regs.is_table(word) && !regs.table_written[word]) void'(rtr_reqs::chk("RTR-REG-021", ok, msg));
      return rtr_reqs::chk(id, ok, msg);
    endfunction

    // Reads one word with RMAP and compares it with the register model
    protected task check_read(int unsigned word, string what = "");
      bit [31:0] d;
      int st;
      rmap.reg_read(word, d, st);
      if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("read single of word %03h", word)))
        void'(check_word(word, d, what));
    endtask

    // Writes one word with RMAP, checks the status the spec gives for it
    // (id names the requirement), updates the model and reads the word back
    protected task check_write(int unsigned word, bit [31:0] d, string id, string what = "");
      int st;
      int exp = regs.write_status(word);
      sync_links();
      rmap.reg_write(word, d, st);
      void'(chk_status(id, st, exp, $sformatf("write %08h to word %03h%s", d, word, what)));
      if (exp == RMAP_ST_OK) regs.write(word, d);
      if (regs.in_map(word)) check_read(word, what);
    endtask

    // returns the time reset was released
    protected task wait_reset_done(output realtime t);
      wait (probe.rstn === 1);
      t = $realtime;
    endtask

    // Both ends of port p in Run. The DUT can get there a character after
    // the partner.
    protected function bit link_up(int p);
      return env.port[p].partner.link_is_up() && probe.link_run[p] === 1;
    endfunction

    protected function bit all_links_up();
      for (int p = 1; p <= n_ports; p++)
        if (!link_up(p)) return 0;
      return 1;
    endfunction

    // ok = 0 if some link is not up tmo from now
    protected task wait_links_up(realtime tmo, output bit ok);
      fork
        begin
          fork
            while (!all_links_up()) @(posedge probe.clk_sys);
            #(tmo);
          join_any
          disable fork;
        end
      join
      ok = all_links_up();
    endtask

    protected function string links_down();
      string s = "";
      for (int p = 1; p <= n_ports; p++)
        if (!link_up(p))
          s = {s, $sformatf(" port %0d (partner in %s, DUT link_run=%b)", p,
                            env.port[p].partner.state.name(), probe.link_run[p])};
      return s;
    endfunction

    protected function void check_no_dut_link_errors();
      for (int p = 1; p <= n_ports; p++)
        if (env.dut_link_errors[p] != 0)
          tb_log::error(name, $sformatf("DUT port %0d reported %0d link errors", p, env.dut_link_errors[p]));
    endfunction

    // Checks the DUT's TX bit period on every port since the last clear_bit_stats()
    protected function void check_dut_bit_period(string id, string what, realtime exp, realtime tol);
      for (int p = 1; p <= n_ports; p++) begin
        realtime mn = env.port[p].rx_from_dut.bit_min;
        realtime mx = env.port[p].rx_from_dut.bit_max;
        int unsigned n = env.port[p].rx_from_dut.bit_cnt;
        void'(rtr_reqs::chk(id, n > 0 && mn >= exp - tol && mx <= exp + tol,
          $sformatf("port %0d %s: %0d bits, period %0.2f to %0.2f ns, expected %0.2f +- %0.2f ns",
                    p, what, n, mn / 1ns, mx / 1ns, exp / 1ns, tol / 1ns)));
      end
    endfunction

    protected function void clear_dut_bit_stats();
      for (int p = 1; p <= n_ports; p++) env.port[p].rx_from_dut.clear_bit_stats();
    endfunction

    // ------------------------------------------------------------ routing

    // n random bytes that cannot be taken for an RMAP reply once delivered
    // (rmap_master::is_reply)
    protected function void rand_bytes(int unsigned n, output bit [7:0] b[$]);
      b.delete();
      repeat (n) b.push_back($urandom());
      if (n > 0 && b[0] == rmap.initiator_la) b[0] = ~b[0];
    endfunction

    // header then payload into DUT port from; returns when the end marker is out
    protected task send_to(int from, bit [7:0] hdr, bit [7:0] payload[$], bit eep = 0);
      env.port[from].send_packet({hdr, payload}, eep);
    endtask

    // A routing table entry in the spec format (spec.adoc, "Routing table entries")
    protected task set_route(bit [7:0] la, int out, bit del, bit valid = 1);
      bit [31:0] e = {valid, 22'b0, del, 3'b0, 5'(out)};
      int st;
      rmap.reg_write(la, e, st);
      if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("write routing table entry %02h = %08h", la, e)))
        regs.write(la, e);
    endtask

    // Waits for every expected packet, then a little longer for a packet
    // that should have been discarded to show up. What is still missing is
    // reported by the scoreboard at the end of the test.
    protected task wait_traffic(realtime tmo);
      env.sb.wait_drained(tmo);
      #(50us);
    endtask

    // Reads port word p and returns ROUTE_ERR (bit 20); -1 without a reply
    protected task read_route_err(int p, output int err);
      bit [31:0] d;
      int st;
      read_word(p, d, st);
      err = (st == RMAP_ST_OK) ? int'(d[20]) : -1;
    endtask

    // A read whose status is checked; d is only valid with st = 0
    protected task read_word(int unsigned word, output bit [31:0] d, output int st);
      rmap.reg_read(word, d, st);
      void'(chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("read single of word %03h", word)));
    endtask

    // A write the router accepts, applied to the model
    protected task write_word(int unsigned word, bit [31:0] d, string what = "");
      int st;
      sync_links();
      rmap.reg_write(word, d, st);
      if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("write %08h to word %03h%s", d, word, what)))
        regs.write(word, d);
    endtask

    // ------------------------------------------------------------- faults

    typedef enum { FAULT_PARITY, FAULT_ESC, FAULT_DISCONNECT, FAULT_CREDIT } fault_e;

    // Makes the DUT drop the link of port p from the partner's side:
    //   FAULT_PARITY      a NULL with a parity error, at the next character slot
    //   FAULT_ESC         ESC ESC and a NULL, at the next character slot
    //   FAULT_DISCONNECT  no transitions on D and S
    //   FAULT_CREDIT      8 FCTs out of turn and a NULL: 64 more credits take
    //                     the DUT's TX credit above 56, whatever it was
    // After the fault the partner stays silent until it sees the link go
    // down too: whatever it sent in between would never reach the DUT, yet
    // the packet monitor would count it (an EOP there would make a cut
    // packet look whole). Returns once both ends are out of Run; the link
    // then restarts on its own (restore_links()). The partner's errors on
    // the way down are expected.
    protected task inject_fault(int p, fault_e f);
      spw_char c = new(SPW_CHAR_NULL);
      bit rx = env.pmon[p].in_packet(0), tx = env.pmon[p].in_packet(1);
      env.cov.cg_fault.sample(int'(f), (rx && tx) ? PH_BOTH : rx ? PH_RX_PACKET : tx ? PH_TX_PACKET : PH_IDLE);
      env.port[p].partner.report_errors = 0;
      case (f)
        FAULT_PARITY: begin
          c.inject_parity_err = 1;
          c.then_mute = 1;
          env.port[p].tx.queue_first(c);
          wait (c.sent);
        end
        FAULT_ESC: begin
          // the error is in the last bits of ESC ESC, and the DUT's receiver
          // runs on the recovered clock: it needs a few more bit edges to
          // decode them, or it would only see a disconnect. A NULL after it
          // carries nothing the packet monitor counts.
          spw_char tail = new(SPW_CHAR_NULL);
          c.inject_esc_err = 1;
          tail.then_mute = 1;
          env.port[p].tx.queue_first(tail);
          env.port[p].tx.queue_first(c); // goes out first
          wait (tail.sent);
        end
        FAULT_CREDIT: begin
          // the partner's own credit count does not see these FCTs; the
          // NULL gives the DUT the bit edges to decode the last one
          spw_char tail = new(SPW_CHAR_NULL);
          tail.then_mute = 1;
          env.port[p].tx.queue_first(tail);
          for (int i = 0; i < 8; i++) begin
            spw_char fct = new(SPW_CHAR_FCT);
            env.port[p].tx.queue_first(fct);
          end
          wait (tail.sent);
        end
        default: env.port[p].tx.mute = 1;
      endcase
      wait_dut_down(p);
      while (env.port[p].partner.link_is_up()) @(posedge probe.clk_sys);
      env.port[p].tx.mute = 0;
    endtask

    // LINK_DISABLE of port p through RMAP (on port 1: p must not be 1)
    protected task set_link_disable(int p, bit dis);
      if (dis) env.port[p].partner.report_errors = 0; // the DUT drops the link on purpose
      write_word(p, dis ? regs.port_rw[p] | 32'h1 : regs.port_rw[p] & ~32'h1,
                 dis ? " (LINK_DISABLE = 1)" : " (LINK_DISABLE = 0)");
      if (dis) begin
        wait_dut_down(p);
        // and the partner, so that later packets are clearly after the change
        while (env.port[p].partner.link_is_up()) @(posedge probe.clk_sys);
        #(2us);
      end
    endtask

    protected task wait_dut_down(int p, realtime tmo = 100us);
      realtime t_end = $realtime + tmo;
      while (probe.link_run[p] === 1 && $realtime < t_end) @(posedge probe.clk_sys);
      if (probe.link_run[p] === 1) tb_log::fatal(name, $sformatf("port %0d still in Run %0t after the fault", p, tmo));
    endtask

    // Waits for every link to be back in Run, then reports partner errors again
    protected task restore_links(realtime tmo = 200us);
      bit ok;
      wait_links_up(tmo, ok);
      if (!ok) tb_log::fatal(name, $sformatf("links not back up after %0t:%s", tmo, links_down()));
      sync_links();
      for (int p = 1; p <= n_ports; p++) env.port[p].partner.report_errors = 1;
    endtask

    // DUT TX bit period of port p since its last clear_bit_stats()
    protected function void check_port_bit_period(int p, string id, string what, realtime exp, realtime tol);
      realtime mn = env.port[p].rx_from_dut.bit_min;
      realtime mx = env.port[p].rx_from_dut.bit_max;
      int unsigned n = env.port[p].rx_from_dut.bit_cnt;
      void'(rtr_reqs::chk(id, n > 0 && mn >= exp - tol && mx <= exp + tol,
        $sformatf("port %0d %s: %0d bits, period %0.2f to %0.2f ns, expected %0.2f +- %0.2f ns",
                  p, what, n, mn / 1ns, mx / 1ns, exp / 1ns, tol / 1ns)));
    endfunction
  endclass

  /// Collects the time-codes the DUT sends, per port
  class tc_catcher extends spw_pkt_listener;
    bit [7:0] got[int][$];

    virtual function void on_packet(spw_packet p);
    endfunction

    virtual function void on_timecode(spw_timecode t);
      if (t.from_dut) got[t.port].push_back(t.value);
    endfunction

    function void clear();
      got.delete();
    endfunction
  endclass

  /// Every port comes up on its own after reset and stays up, at 10 Mb/s:
  ///   RTR-PORT-002  links start without configuration
  ///   RTR-PORT-003  10 Mb/s until Run
  ///   RTR-PORT-004  RUN_DIV resets to 19, so Run is also 10 Mb/s
  class router_link_up_test extends router_base_test;
    realtime link_up_tmo = 100us;
    realtime hold_time = 200us;
    realtime bit_10mbps = 100ns;
    realtime bit_tol = 1ns; // the TX bit enable is a whole number of clk_tx cycles

    function new(router_env env);
      super.new(env, "router_link_up_test");
    endfunction

    virtual task body();
      bit ok;
      realtime t_reset;
      wait_reset_done(t_reset);
      clear_dut_bit_stats();
      wait_links_up(link_up_tmo, ok);
      if (rtr_reqs::chk("RTR-PORT-002", ok,
            ok ? $sformatf("all %0d ports in Run %0.2fus after reset", n_ports, ($realtime - t_reset) / 1us)
               : $sformatf("not in Run %0t after reset:%s", link_up_tmo, links_down()))) begin
        check_dut_bit_period("RTR-PORT-003", "before Run", bit_10mbps, bit_tol);
        clear_dut_bit_stats();

        #(hold_time);
        for (int p = 1; p <= n_ports; p++)
          void'(rtr_reqs::chk("RTR-PORT-002", env.port[p].partner.link_ups == 1 && link_up(p),
            $sformatf("port %0d stayed in Run for %0t: %0d link ups, partner in %s, DUT link_run=%b",
                      p, hold_time, env.port[p].partner.link_ups,
                      env.port[p].partner.state.name(), probe.link_run[p])));
        check_dut_bit_period("RTR-PORT-004", "in Run with RUN_DIV reset value", bit_10mbps, bit_tol);
        check_no_dut_link_errors();
      end
    endtask
  endclass

  /// Reads the whole register map after reset and compares it with the spec:
  ///   RTR-RST-004  routing table invalid after reset
  ///   RTR-REG-001  holes read 0
  ///   RTR-REG-010/011/030  port words and router registers at reset
  ///   RTR-CFG-010  read incrementing of the whole map (0x428 bytes), read single
  ///   RTR-MEM-002  single reads give the same data as the incrementing read
  class router_reg_reset_test extends router_base_test;
    function new(router_env env);
      super.new(env, "router_reg_reset_test");
    endfunction

    virtual task body();
      bit [31:0] w[$];
      int st;
      int unsigned singles[$] = '{'h000, 'h001, n_ports, 'h020, 'h0FE, 'h0FF};
            bring_up();

      rmap.reg_read_inc(0, router_reg_model::MAP_END + 1, w, st);
      if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, "read incrementing of the whole map"))
        foreach (w[i]) void'(check_word(i, w[i], " (whole map read)"));

      for (int unsigned a = 'h100; a <= router_reg_model::MAP_END; a++) singles.push_back(a);
      foreach (singles[i]) begin
        bit [31:0] d;
        rmap.reg_read(singles[i], d, st);
        if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("read single of word %03h", singles[i]))) begin
          void'(check_word(singles[i], d, " (single read)"));
          if (w.size() > singles[i])
            void'(rtr_reqs::chk("RTR-MEM-002", d == w[singles[i]],
              $sformatf("word %03h: single read %08h, incrementing read %08h", singles[i], d, w[singles[i]])));
        end
      end
    endtask
  endclass

  /// RMAP access rules of the configuration port (spec.adoc, "Configuration
  /// port and RMAP" and "Register map"), one directed case after another.
  /// Every command goes in through port 1 and replies on path {0,0,0,1}.
  class router_reg_access_test extends router_base_test;
    realtime no_reply_wait = 300us;

    function new(router_env env);
      super.new(env, "router_reg_access_test");
      test_timeout = 50ms;
    endfunction

    virtual task body();
            bring_up();

      rw_registers();
      read_only_registers();
      holes_and_read_only_bits();
      table_entries();
      read_modify_write();
      read_incrementing();
      address_errors();
      length_errors();
      command_codes();
      bad_data();
      target_address();
      discards();
      reply_address_lengths();
      destination_key();
      // last: today's RTL compares the whole word with the key, so this
      // can lock every later command out (RTR-REG-030)
      key_reserved_bits();

    endtask

    // ------------------------------------------------------------ helpers

    // A command that should get a reply with status exp. A write checks
    // that word 0x106 (GENERAL_PURPOSE) is unchanged afterwards.
    protected task expect_status(rmap_cmd c, int exp, string id, string what);
      rmap_reply r;
      rmap.transact(c, r);
      void'(chk_status(id, rmap_master::reply_status(r), exp, what));
      if (c.is_write() || c.cmd == RMAP_RMW) check_read('h106, {" after ", what});
    endtask

    protected task expect_discard(rmap_cmd c, string what);
      bit ok;
      rmap.expect_no_reply(c, no_reply_wait, ok);
      void'(rtr_reqs::chk("RTR-CFG-032", ok, $sformatf("%s: %s", what, ok ? "no reply" : "got a reply")));
      check_read('h106, {" after ", what}); // no effect, and the target still answers
    endtask

    // a write of d to GENERAL_PURPOSE (0x106)
    protected function rmap_cmd gp_write(bit [31:0] d);
      rmap_cmd c = rmap.new_cmd(RMAP_WRITE, 'h106 * 4, 4);
      c.data = '{d[31:24], d[23:16], d[15:8], d[7:0]};
      return c;
    endfunction

    // -------------------------------------------------------------- cases

    // RTR-REG-030: the writable router registers keep what is written
    protected task rw_registers();
      check_write('h102, $urandom(), "RTR-CFG-010", " (ROUTER_CONTROL)");
      check_write('h106, $urandom(), "RTR-CFG-010", " (GENERAL_PURPOSE)");
      check_write('h108, $urandom(), "RTR-CFG-010", " (CLOCK_CONTROL)");
      check_write('h107, 32'hFFFF_FFFE, "RTR-CFG-010", " (TIME_CODE_ENABLE = 0, reserved bits set)");
      check_write('h107, 32'h0000_0001, "RTR-CFG-010", " (TIME_CODE_ENABLE = 1)");
    endtask

    // RTR-CFG-016: writes to read-only registers fail with status 10
    protected task read_only_registers();
      int unsigned ro[] = '{'h100, 'h101, 'h103, 'h104, 'h105};
      foreach (ro[i]) check_write(ro[i], 32'hFFFF_FFFF, "RTR-CFG-016");
    endtask

    // RTR-CFG-017, RTR-REG-001, RTR-REG-011, RTR-REG-012: writes to holes
    // and read-only bits succeed with no effect; ERR_CLR reads 0
    protected task holes_and_read_only_bits();
      if (n_ports < 31) check_write('h01F, 32'hFFFF_FFFF, "RTR-CFG-017", " (hole)");
      check_write('h0FF, 32'hFFFF_FFFF, "RTR-CFG-017", " (hole)");
      check_write('h000, 32'hFFFF_FFFF, "RTR-CFG-017", " (port 0 word)");
      // port N: keep the link up (start, auto start, not disabled), set every other bit
      check_write(n_ports, 32'hFFFF_F93E, "RTR-CFG-017", " (port word, reserved, read-only and ERR_CLR bits set)");
    endtask

    // RTR-REG-020: entry layout, an entry for a port that does not exist is stored invalid
    protected task table_entries();
      check_write('h030, 32'h8000_0100 | n_ports, "RTR-CFG-010", " (valid, delete header, port N)");
      check_write('h030, 32'hFFFF_FFFF, "RTR-CFG-010", " (every bit set)");
      check_write('h030, 32'h0000_0000, "RTR-CFG-010", " (cleared)");
    endtask

    // RTR-CFG-015: (data & mask) | (old & ~mask), reply with the old value
    protected task read_modify_write();
      bit [31:0] old, d = $urandom(), mask = $urandom();
      int st;
      check_write('h106, $urandom(), "RTR-CFG-010");
      rmap.reg_rmw('h106, d, mask, old, st);
      if (chk_status("RTR-CFG-015", st, RMAP_ST_OK, "read-modify-write of word 106")) begin
        void'(rtr_reqs::chk("RTR-CFG-015", old == regs.general_purpose,
          $sformatf("read-modify-write replied %08h, old value %08h", old, regs.general_purpose)));
        regs.write('h106, (d & mask) | (regs.general_purpose & ~mask));
      end
      check_read('h106, " after read-modify-write");

      rmap.reg_rmw('h100, d, mask, old, st);
      void'(chk_status("RTR-CFG-016", st, RMAP_ST_NOT_AUTH, "read-modify-write of NETWORK_DISCOVERY"));
      check_read('h100, " after read-modify-write");
    endtask

    // RTR-CFG-010, RTR-CFG-013: read incrementing inside and across the end of the map
    protected task read_incrementing();
      bit [31:0] w[$];
      int st;
      rmap.reg_read_inc('h100, 10, w, st);
      if (chk_status("RTR-CFG-010", st, RMAP_ST_OK, "read incrementing of the router registers"))
        foreach (w[i]) void'(check_word('h100 + i, w[i], " (incrementing read)"));

      rmap.reg_read_inc('h104, 8, w, st);
      void'(chk_status("RTR-CFG-013", st, RMAP_ST_NOT_AUTH, "read incrementing of words 104 to 10B"));
      rmap.reg_read_inc('h10A, 1, w, st, RMAP_READ_SINGLE);
      void'(chk_status("RTR-CFG-013", st, RMAP_ST_NOT_AUTH, "read single of word 10A"));
      check_write('h10A, 32'h1234_5678, "RTR-CFG-013");
    endtask

    // RTR-CFG-012: byte addresses must be word aligned, the extended address 0
    protected task address_errors();
      rmap_cmd c = rmap.new_cmd(RMAP_READ_SINGLE, 'h106 * 4 + 1, 4);
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-012", "read single at byte address 419");
      c = gp_write($urandom());
      c.addr = 'h106 * 4 + 2;
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-012", "write at byte address 41A");
      c = rmap.new_cmd(RMAP_READ_SINGLE, 'h106 * 4, 4);
      c.ext_addr = 8'h01;
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-012", "read single with extended address 1");
    endtask

    // Status 10 for a bad data length, 11 for a read-modify-write that is not 8 bytes
    protected task length_errors();
      rmap_cmd c = rmap.new_cmd(RMAP_READ_SINGLE, 'h106 * 4, 8);
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-010", "read single of 8 bytes");
      c = rmap.new_cmd(RMAP_READ_INC, 'h100 * 4, 6);
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-010", "read incrementing of 6 bytes");
      c = rmap.new_cmd(RMAP_READ_INC, 0, 'h42C);
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-013", "read incrementing of 0x42C bytes");
      c = gp_write($urandom());
      c.data_len = 8;
      c.data = {c.data, c.data};
      expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-010", "write of 8 bytes");
      c = rmap.new_cmd(RMAP_RMW, 'h106 * 4, 4);
      c.data = '{8'h11, 8'h22, 8'h33, 8'h44};
      expect_status(c, RMAP_ST_RMW_LENGTH, "RTR-CFG-010", "read-modify-write of 4 bytes");
    endtask

    // RTR-CFG-010, RTR-CFG-011: unsupported writes get status 10, unused
    // codes and packet types status 2. Only codes with the reply bit set:
    // without it no reply can come back.
    protected task command_codes();
      bit [3:0] writes[] = '{4'b1010, 4'b1011, 4'b1111};
      rmap_cmd c;
      foreach (writes[i]) begin
        c = gp_write($urandom());
        c.cmd = writes[i];
        expect_status(c, RMAP_ST_NOT_AUTH, "RTR-CFG-010", $sformatf("write command %04b", writes[i]));
      end
      c = rmap.new_cmd(4'b0110, 'h106 * 4, 4);
      expect_status(c, RMAP_ST_UNUSED, "RTR-CFG-011", "command code 0110");
      c = rmap.new_cmd(RMAP_READ_SINGLE, 'h106 * 4, 4);
      c.pkt_type = 2'b10;
      expect_status(c, RMAP_ST_UNUSED, "RTR-CFG-011", "packet type 10");
    endtask

    // RTR-CFG-014: nothing is written unless the data and its CRC are complete and right
    protected task bad_data();
      rmap_cmd c = gp_write($urandom());
      c.data_crc_xor = 8'hFF;
      expect_status(c, RMAP_ST_DATA_CRC, "RTR-CFG-014", "write with a bad data CRC");

      c = gp_write($urandom());
      c.cut_at = c.data_start() + 2; // 2 of the 4 data bytes
      expect_status(c, RMAP_ST_EARLY_EOP, "RTR-CFG-014", "write ended by EOP in the data");

      c = gp_write($urandom());
      c.cut_at = c.data_start() + 2;
      c.end_eep = 1;
      expect_status(c, RMAP_ST_EARLY_EEP, "RTR-CFG-014", "write ended by EEP in the data");

      c = gp_write($urandom());
      c.extra = '{8'h00};
      expect_status(c, RMAP_ST_TOO_MUCH_DATA, "RTR-CFG-014", "write with a byte after the data CRC");
    endtask

    // RTR-CFG-002: the target logical address must be 0xFE
    protected task target_address();
      rmap_cmd c = rmap.new_cmd(RMAP_READ_SINGLE, 'h106 * 4, 4);
      c.target_la = 8'hFD;
      expect_status(c, RMAP_ST_TARGET_LA, "RTR-CFG-002", "read single to target logical address FD");
    endtask

    // RTR-CFG-032: commands discarded without a reply and without effect
    protected task discards();
      rmap_cmd c = gp_write($urandom());
      c.protocol_id = 8'h02;
      expect_discard(c, "write with protocol identifier 2");

      c = gp_write($urandom());
      c.hdr_crc_xor = 8'hFF;
      expect_discard(c, "write with a bad header CRC");

      c = gp_write($urandom());
      c.initiator_la = 8'h1F;
      expect_discard(c, "write from initiator logical address 1F");

      c = gp_write($urandom());
      c.reply_addr = '{8'h00, 8'h03, 8'h00, 8'h01};
      expect_discard(c, "write with reply address 00 03 00 01");

      c = gp_write($urandom());
      c.reply_addr = '{8'h00, 8'h00, 8'h00, 8'h00};
      expect_discard(c, "write with reply address 00 00 00 00");

      c = gp_write($urandom());
      c.cut_at = c.target_path.size() + 8; // in the middle of the header
      expect_discard(c, "write ended by EOP in the header");
    endtask

    // RTR-CFG-018: reply address lengths 0 to 3 are all accepted. Length 0
    // replies by the initiator logical address, routed by the table.
    protected task reply_address_lengths();
      int via = rmap.via_port;
      for (int len = 0; len <= 3; len++) begin
        rmap_cmd c;
        rmap_reply r;
        bit [7:0] ra[$];
        bit [31:0] d = $urandom();
        int st;
        if (len == 0) check_write(rmap.initiator_la, 32'h8000_0000 | via, "RTR-CFG-010", " (route back to the initiator)");
        if (len > 0) begin
          repeat (4 * len - 1) ra.push_back(8'h00);
          ra.push_back(8'(via));
        end

        c = rmap.new_cmd(RMAP_READ_SINGLE, 'h109 * 4, 4);
        c.reply_addr = ra;
        rmap.transact(c, r);
        st = rmap_master::reply_status(r);
        void'(rtr_reqs::chk("RTR-CFG-018", st == RMAP_ST_OK,
          $sformatf("read single with reply address length %0d: status %0d", len, st)));
        if (st == RMAP_ST_OK) void'(check_word('h109, r.word(0)));

        c = gp_write(d);
        c.reply_addr = ra;
        rmap.transact(c, r);
        st = rmap_master::reply_status(r);
        if (rtr_reqs::chk("RTR-CFG-018", st == RMAP_ST_OK,
              $sformatf("write with reply address length %0d: status %0d", len, st)))
          regs.write('h106, d);
        check_read('h106);
      end
      check_write(rmap.initiator_la, 0, "RTR-CFG-010", " (route removed)");
    endtask

    // RTR-CFG-020, RTR-CFG-021: a wrong key is rejected; the key is writable
    protected task destination_key();
      bit [7:0] new_key = 8'h55;
      int st;
      rmap_cmd c = gp_write($urandom());
      c.key = ~rmap.key;
      expect_status(c, RMAP_ST_KEY, "RTR-CFG-020", "write with a wrong key");

      set_key(new_key);
      c = gp_write($urandom());
      c.key = regs.rst_dest_key;
      expect_status(c, RMAP_ST_KEY, "RTR-CFG-020", "write with the old key after a key change");
      set_key(regs.rst_dest_key);
    endtask

    // writes DESTINATION_KEY with the current key, then reads it back with the new one
    protected task set_key(bit [7:0] k);
      int st;
      rmap.reg_write('h109, 32'(k), st);
      if (chk_status("RTR-CFG-021", st, RMAP_ST_OK, $sformatf("write %02h to DESTINATION_KEY", k))) begin
        regs.write('h109, 32'(k));
        rmap.key = k;
      end
      check_read('h109, " with the new key");
    endtask

    // RTR-REG-030: DESTINATION_KEY is [7:0], the rest reads 0 and does not
    // take part in the key check
    protected task key_reserved_bits();
      bit [31:0] d;
      int st;
      rmap.reg_write('h109, {24'hFFFFFF, rmap.key}, st);
      void'(chk_status("RTR-CFG-010", st, RMAP_ST_OK, "write DESTINATION_KEY with the reserved bits set"));
      regs.write('h109, {24'hFFFFFF, rmap.key});
      rmap.reg_read('h109, d, st);
      void'(rtr_reqs::chk("RTR-REG-030", st == RMAP_ST_OK && d == regs.value('h109),
        $sformatf("DESTINATION_KEY after a write with the reserved bits set: status %0d, read %08h, expected %08h",
                  st, d, regs.value('h109))));
    endtask
  endclass

  /// Path addressing between every pair of SpaceWire ports, all inputs
  /// sending at once. The scoreboard checks each packet:
  ///   RTR-RTE-001  header 1..N goes out of that port with the header deleted
  ///   RTR-RTE-006  a packet may go back out of the port it came in on
  ///   RTR-RTE-020 to 024, RTR-ARB-001/002: nothing lost, repeated or mixed,
  ///                in order per input, while several inputs share each
  ///                output; packets longer than the 64-entry FIFOs stall
  class router_path_test extends router_base_test;
    int unsigned n_per_port = 20;
    int unsigned max_len = 200;

    function new(router_env env);
      super.new(env, "router_path_test");
      test_timeout = 50ms;
    endfunction

    virtual task body();
      bring_up();
      for (int p = 1; p <= n_ports; p++) begin
        automatic int from = p;
        fork
          stream(from);
        join_none
      end
      wait fork;
      wait_traffic(5ms);
      check_no_dut_link_errors();
    endtask

    // random destinations and lengths, 1 in 10 ended by an EEP; length 0
    // sends the header alone, which comes out as an empty packet
    protected task stream(int from);
      repeat (n_per_port) begin
        bit [7:0] payload[$];
        rand_bytes($urandom_range(max_len), payload);
        send_to(from, 8'($urandom_range(n_ports, 1)), payload, $urandom_range(9) == 0);
      end
    endtask
  endclass

  /// Logical addressing through the routing table, all inputs at once:
  ///   RTR-RTE-002  a valid entry sends the packet out of its port
  ///   RTR-RTE-004  DELETE_HDR = 1 deletes the header, 0 keeps it
  ///   RTR-RTE-005  only the header is deleted: the byte it exposes is often
  ///                an address, and must not be looked at
  ///   RTR-RTE-010  VALID = 0, never written (RTR-REG-021), or written with
  ///                PORT > N (RTR-REG-020): discarded
  ///   RTR-RTE-003  an entry can select port 0: an RMAP command addressed
  ///                only by logical address FE
  /// Until the RTL has the entry format, the deliveries are XFAILs.
  class router_logical_test extends router_base_test;
    int unsigned n_per_port = 20;
    int unsigned max_len = 100;

    bit [7:0] las[$]; // logical addresses the traffic uses

    function new(router_env env);
      super.new(env, "router_logical_test");
      test_timeout = 50ms;
    endfunction

    virtual task body();
      bit [7:0] la = 8'h41; // 0x40 is the RMAP master's initiator address
      bring_up();

      // two addresses per port, one keeping the header, one deleting it
      for (int q = 1; q <= n_ports; q++)
        for (int del = 0; del <= 1; del++) begin
          set_route(la, q, del);
          las.push_back(la++);
        end
      set_route(la, 1, 0, 0);                        // VALID = 0, but a port in the entry
      las.push_back(la++);
      if (n_ports < 31) begin
        set_route(la, n_ports + 1, 0);               // stored invalid
        las.push_back(la++);
      end
      las.push_back(la);                             // never written

      for (int p = 1; p <= n_ports; p++) begin
        automatic int from = p;
        fork
          stream(from);
        join_none
      end
      wait fork;

      to_port_0();
      wait_traffic(5ms);
      check_no_dut_link_errors();
    endtask

    protected task stream(int from);
      bit [7:0] addrs[] = '{8'h00, 8'h01, 8'(n_ports), 8'h1F, 8'hFE, 8'hFF};
      repeat (n_per_port) begin
        bit [7:0] payload[$];
        rand_bytes($urandom_range(max_len, 1), payload);
        // RTR-RTE-005: half the time the exposed byte is an address
        if ($urandom_range(1)) payload[0] = addrs[$urandom_range(addrs.size() - 1)];
        send_to(from, las[$urandom_range(las.size() - 1)], payload, $urandom_range(9) == 0);
      end
    endtask

    // RTR-RTE-003: logical address FE to port 0, header kept, so the RMAP
    // target sees the command as if it came by path address 0
    protected task to_port_0();
      rmap_cmd c;
      rmap_reply r;
      set_route(8'hFE, 0, 0);
      c = rmap.new_cmd(RMAP_READ_SINGLE, 'h109 * 4, 4);
      c.target_path = {};
      rmap.transact(c, r);
      void'(rtr_reqs::chk("RTR-RTE-003", rmap_master::reply_status(r) == RMAP_ST_OK,
        $sformatf("read single by logical address FE: status %0d", rmap_master::reply_status(r))));
      set_route(8'hFE, 0, 0, 0);
    endtask
  endclass

  /// Packets the router throws away, and the error it records:
  ///   RTR-RTE-010  path N+1 to 31, header 255, logical address with no
  ///                valid entry: discarded up to and including the EOP/EEP
  ///   RTR-RTE-012  destination not in Run: discarded at once
  ///   RTR-RTE-015  an EOP or EEP with no packet is dropped
  ///   RTR-RTE-011  each discard sets ROUTE_ERR in the input's port word,
  ///                port 0 included; ERR_CLR clears it
  /// Every discard is followed by a good packet from the same input, which
  /// shows the input dropped exactly the bad packet and moved on.
  class router_discard_test extends router_base_test;
    bit discarded[]; // inputs that should have ROUTE_ERR set

    function new(router_env env);
      super.new(env, "router_discard_test");
      test_timeout = 50ms;
    endfunction

    virtual task body();
      bit [7:0] bad[$] = '{8'd31, 8'hFF, 8'h7F}; // 0x7F: never written, invalid after reset
      int k = 0;
      bring_up();
      discarded = new[n_ports + 1];
      if (n_ports < 31) bad.push_front(8'(n_ports + 1));

      foreach (bad[i]) begin
        bad_then_good(k % n_ports + 1, bad[i]);
        k++;
      end
      empty_packets();
      dest_not_in_run();
      if (n_ports < 31) reply_discarded();
      wait_traffic(1ms);
      route_errors();
    endtask

    // a bad packet then a good one from the same input
    protected task bad_then_good(int from, bit [7:0] hdr, bit eep = 0);
      bit [7:0] payload[$];
      rand_bytes($urandom_range(100, 1), payload);
      send_to(from, hdr, payload, eep);
      discarded[from] = 1;
      good_packet(from);
    endtask

    // to the next port in Run after from
    protected task good_packet(int from);
      bit [7:0] payload[$];
      int q = from % n_ports + 1;
      while (!link_up(q)) q = q % n_ports + 1;
      rand_bytes($urandom_range(20, 1), payload);
      send_to(from, 8'(q), payload);
    endtask

    // RTR-RTE-015: an end marker alone, not counted as a discard
    protected task empty_packets();
      bit [7:0] none[$];
      env.port[1].send_packet(none, 0);
      good_packet(1);
      env.port[2].send_packet(none, 1);
      good_packet(2);
    endtask

    // RTR-RTE-012: port N disabled, a packet for it from port 1 is dropped
    // at once and port 1 goes on
    protected task dest_not_in_run();
      int d = n_ports;
      set_link_disable(d, 1);
      sync_links();
      bad_then_good(1, 8'(d));
      set_link_disable(d, 0);
      restore_links();
    endtask

    // RTR-RTE-010, RTR-RTE-011 on port 0: a reply to path N+1 is discarded
    protected task reply_discarded();
      rmap_cmd c = rmap.new_cmd(RMAP_READ_SINGLE, 'h109 * 4, 4);
      bit ok;
      c.reply_addr = '{8'h00, 8'h00, 8'h00, 8'(n_ports + 1)};
      rmap.expect_no_reply(c, 300us, ok);
      void'(rtr_reqs::chk("RTR-RTE-010", ok, $sformatf("reply to path address %0d: %s", n_ports + 1,
                                                        ok ? "discarded" : "came out")));
      discarded[0] = 1;
    endtask

    // RTR-RTE-011: ROUTE_ERR set on every input that discarded, then cleared by ERR_CLR
    protected task route_errors();
      for (int p = 0; p <= n_ports; p++) begin
        int err;
        int st;
        if (!discarded[p]) continue;
        read_route_err(p, err);
        if (err < 0) continue;
        if (!rtr_reqs::chk("RTR-RTE-011", err == 1, $sformatf("port %0d ROUTE_ERR after a discard: %0d", p, err)))
          continue;
        rmap.reg_write(p, ((p == 0) ? 0 : regs.port_rw[p]) | 32'h8000_0000, st);
        void'(chk_status("RTR-CFG-010", st, RMAP_ST_OK, $sformatf("write ERR_CLR to port word %0d", p)));
        read_route_err(p, err);
        if (err >= 0)
          void'(rtr_reqs::chk("RTR-RTE-011", err == 0, $sformatf("port %0d ROUTE_ERR after ERR_CLR: %0d", p, err)));
      end
    endtask
  endclass

  /// Time-codes, one at a time, against a model of the router's register:
  ///   RTR-TC-001  the register resets to 0 (read as TIME_CODE, 0x104)
  ///   RTR-TC-002  valid = register + 1 mod 64, including 63 -> 0
  ///   RTR-TC-003  every time-code updates the register, valid or not
  ///   RTR-TC-004  a valid one goes out of every port in Run but its own,
  ///               only while TC_EN = 1
  ///   RTR-TC-005  an invalid one goes nowhere
  ///   RTR-TC-007  control flags other than 00: ignored (last, since today's
  ///               RTL takes them as time-codes and the register then differs)
  /// RTR-TC-006 (several in one cycle) is in router_sva.
  class router_tc_test extends router_base_test;
    realtime settle = 20us; // a time-code takes 1.4 us per hop at 10 Mb/s
    tc_catcher catcher = new();
    bit [5:0] tc_reg;

    function new(router_env env);
      super.new(env, "router_tc_test");
    endfunction

    virtual task body();
      bring_up();
      for (int p = 1; p <= n_ports; p++) env.pmon[p].listeners.push_back(catcher);

      check_tc_reg("RTR-TC-001", "after reset");
      send_tc(1, 1, "RTR-TC-004", "first valid time-code");
      send_tc(2, 2, "RTR-TC-004", "valid time-code from another port");
      send_tc(n_ports, 2, "RTR-TC-005", "repeated time-code");
      send_tc(1, 10, "RTR-TC-005", "time-code that skips ahead");
      check_tc_reg("RTR-TC-003", "after an invalid time-code");
      send_tc(2, 11, "RTR-TC-003", "next after the invalid one");
      send_tc(1, 63, "RTR-TC-005", "time-code 63");
      send_tc(2, 0, "RTR-TC-002", "0 after 63");

      write_word('h107, 0, " (TC_EN = 0)");
      send_tc(1, 1, "RTR-TC-004", "valid time-code with TC_EN = 0");
      write_word('h107, 1, " (TC_EN = 1)");
      send_tc(1, 2, "RTR-TC-004", "next valid time-code, TC_EN = 1 again");

      send_tc(1, {2'b01, 6'd3}, "RTR-TC-007", "broadcast code with flags 01");
      send_tc(2, {2'b10, 6'd3}, "RTR-TC-007", "broadcast code with flags 10");
      send_tc(1, 3, "RTR-TC-004", "valid time-code after the broadcast codes", "RTR-TC-007");
      check_tc_reg("RTR-TC-003", "at the end", "RTR-TC-007");
    endtask

    // Sends v into port from, then checks every port for the forwarded copy.
    // dep: a pending requirement the check also needs, if any.
    protected task send_tc(int from, bit [7:0] v, string id, string what, string dep = "");
      spw_char c = new(SPW_CHAR_TIMECODE, v);
      string deps[$];
      bit flags_ok = v[7:6] == 2'b00;
      bit fwd = flags_ok && v[5:0] == 6'(tc_reg + 1) && regs.tc_en;
      if (flags_ok) tc_reg = v[5:0];
      regs.tc_reg = tc_reg;
      if (dep != "") deps.push_back(dep);

      catcher.clear();
      env.port[from].tx.send(c);
      #(settle);
      for (int q = 1; q <= n_ports; q++) begin
        bit exp = fwd && q != from && link_up(q);
        bit [7:0] got[$];
        bit ok;
        if (catcher.got.exists(q)) got = catcher.got[q];
        ok = exp ? (got.size() == 1 && got[0] == v) : got.size() == 0;
        void'(rtr_reqs::chk_dep(id, deps, ok,
          $sformatf("%s: %02h into port %0d, port %0d sent %p, expected %s", what, v, from, q, got,
                    exp ? $sformatf("%02h", v) : "nothing")));
      end
    endtask

    protected task check_tc_reg(string id, string what, string dep = "");
      bit [31:0] d;
      int st;
      string deps[$] = '{"RTR-REG-030"}; // TIME_CODE is plain storage today
      if (dep != "") deps.push_back(dep);
      read_word('h104, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk_dep(id, deps, d == 32'(tc_reg),
          $sformatf("TIME_CODE %s: %08h, expected %08h", what, d, 32'(tc_reg))));
    endtask
  endclass

  /// A link drops while a packet crosses the router:
  ///   RTR-RTE-014  the source drops: what got through reaches the
  ///                destination, ended by an EEP
  ///   RTR-RTE-013  the destination drops: the rest of the packet is
  ///                discarded, nothing of it comes out after the link is
  ///                back, and the input sets ROUTE_ERR (RTR-RTE-011)
  /// After each one, a packet on the same path shows both ports recovered.
  class router_link_drop_test extends router_base_test;
    function new(router_env env);
      super.new(env, "router_link_drop_test");
      test_timeout = 20ms;
    endfunction

    virtual task body();
      bring_up();
      source_drop(1, n_ports);
      dest_drop(1, n_ports);
      wait_traffic(1ms);
      check_no_dut_link_errors_but(1, n_ports);
    endtask

    // 40 bytes, then a byte with a parity error, then nothing. The
    // scoreboard expects what went in at b, ended by an EEP (on_partial).
    protected task source_drop(int a, int b);
      bit [7:0] payload[$];
      spw_char c;
      int k = 40;
      rand_bytes(k + 1, payload);

      env.port[a].partner.report_errors = 0;
      c = new(SPW_CHAR_DATA, 8'(b));
      env.port[a].tx.queue(c);
      for (int i = 0; i < k; i++) begin
        c = new(SPW_CHAR_DATA, payload[i]);
        env.port[a].tx.queue(c);
      end
      c = new(SPW_CHAR_DATA, payload[k]);
      c.inject_parity_err = 1;
      env.port[a].tx.send(c);
      wait_dut_down(a);
      restore_links();
      after_drop(a, b);
    endtask

    // 200 bytes; the destination drops 40 us in, while it is being forwarded
    protected task dest_drop(int a, int b);
      rtr_expect e = new();
      bit [7:0] payload[$];
      int err;
      rand_bytes(200, payload);

      e.in_port = a;
      e.out_port = -1;
      e.sent = {8'(b), payload};
      e.id = "RTR-RTE-013";
      e.what = "destination link dropped 40 us into the packet";
      env.sb.skip_next(a);
      env.sb.expect_packet(e);

      fork
        send_to(a, 8'(b), payload);
      join_none
      #(40us);
      inject_fault(b, FAULT_PARITY);
      wait fork;
      restore_links();
      after_drop(a, b);

      read_route_err(a, err);
      if (err >= 0)
        void'(rtr_reqs::chk_dep("RTR-RTE-013", '{"RTR-RTE-011"}, err == 1,
          $sformatf("port %0d ROUTE_ERR after its destination dropped: %0d", a, err)));
    endtask

    // the same path works again, and nothing of the cut packet is left over
    protected task after_drop(int a, int b);
      bit [7:0] payload[$];
      rand_bytes(30, payload);
      send_to(a, 8'(b), payload);
      env.sb.wait_drained(200us);
    endtask

    protected function void check_no_dut_link_errors_but(int a, int b);
      for (int p = 1; p <= n_ports; p++)
        if (p != a && p != b && env.dut_link_errors[p] != 0)
          tb_log::error(name, $sformatf("DUT port %0d reported %0d link errors", p, env.dut_link_errors[p]));
    endfunction
  endclass

  /// Error causes in the port word (spec.adoc, "Link status"):
  ///   RTR-PORT-011  a link that leaves Run on an error records the cause:
  ///                 ERR_DISCONNECT (21), ERR_PARITY (22), ERR_ESC (23),
  ///                 ERR_CREDIT (24)
  ///   RTR-PORT-012  the codec reports the causes separately (the same check:
  ///                 the router can only tell them apart that way)
  ///   RTR-PORT-013  a credit error (FCTs beyond 56) sets ERR_CREDIT
  ///   RTR-REG-031   ERROR_ACTIVE (0x103) shows the port
  ///   RTR-PORT-016  ERR_CLR clears them
  ///   RTR-PORT-014  leaving Run through LINK_DISABLE is not an error
  /// Faults go on ports 2 to N: RMAP runs through port 1.
  class router_port_error_test extends router_base_test;
    function new(router_env env);
      super.new(env, "router_port_error_test");
      test_timeout = 20ms;
    endfunction

    virtual task body();
      fault_e faults[] = '{FAULT_DISCONNECT, FAULT_PARITY, FAULT_ESC, FAULT_CREDIT};
      bring_up();
      foreach (faults[i]) begin
        int p = i % (n_ports - 1) + 2;
        int unsigned n_err = env.dut_link_errors[p];
        inject_fault(p, faults[i]);
        restore_links();
        if (env.dut_link_errors[p] == n_err)
          tb_log::warning(name, $sformatf("port %0d left Run on %s without an o_link_error pulse", p, faults[i].name()));
        check_cause(p, faults[i]);
      end
      disable_is_not_error(n_ports);
    endtask

    protected task check_cause(int p, fault_e f);
      bit [31:0] d;
      bit [4:0] errs; // bits 24:20 of the port word
      bit [3:0] exp;
      bit ok;
      string msg;
      int st;
      case (f)
        FAULT_DISCONNECT: exp = 4'b0001;
        FAULT_PARITY: exp = 4'b0010;
        FAULT_ESC: exp = 4'b0100;
        FAULT_CREDIT: exp = 4'b1000;
      endcase

      read_word(p, d, st);
      if (st != RMAP_ST_OK) return;
      errs = d[24:20];
      ok = d[24:21] == exp;
      msg = $sformatf("port %0d after %s: error bits 24:21 = %04b, expected %04b", p, f.name(), d[24:21], exp);
      void'(rtr_reqs::chk("RTR-PORT-011", ok, msg));
      void'(rtr_reqs::chk("RTR-PORT-012", ok, msg));
      if (f == FAULT_CREDIT) void'(rtr_reqs::chk("RTR-PORT-013", ok, msg));

      read_word('h103, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk("RTR-REG-031", d[p] == 1,
          $sformatf("ERROR_ACTIVE %08h after an error on port %0d", d, p)));

      if (errs == 0) return; // nothing to clear (RTR-PORT-011 has failed)
      write_word(p, regs.port_rw[p] | 32'h8000_0000, " (ERR_CLR)");
      read_word(p, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk("RTR-PORT-016", d[24:20] == 0,
          $sformatf("port %0d after ERR_CLR: error bits 24:20 = %05b", p, d[24:20])));
    endtask

    protected task disable_is_not_error(int p);
      bit [31:0] d;
      int st;
      set_link_disable(p, 1);
      set_link_disable(p, 0);
      restore_links();
      read_word(p, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk("RTR-PORT-014", d[24:20] == 0,
          $sformatf("port %0d after LINK_DISABLE: error bits 24:20 = %05b", p, d[24:20])));
    endtask
  endclass

  /// Changing the TX rate of a port (spec.adoc, "Link control"):
  ///   RTR-PORT-006  a port word write in Run leaves RUN_DIV alone and
  ///                 applies the other fields; outside Run RUN_DIV is written
  ///   RTR-PORT-003  10 Mb/s from link start until Run
  ///   RTR-PORT-004  200 MHz / (RUN_DIV + 1) in Run
  ///   RTR-PORT-005  a RUN_DIV in 0..99 works: traffic in both directions
  /// On port N; RMAP runs through port 1.
  class router_run_div_test extends router_base_test;
    bit [6:0] div = 4; // 40 Mb/s
    realtime bit_tol = 1ns;

    function new(router_env env);
      super.new(env, "router_run_div_test");
      test_timeout = 20ms;
    endfunction

    virtual task body();
      int p = n_ports;
      bring_up();
      write_in_run(p);
      change_rate(p);
      traffic(p);
    endtask

    // RUN_DIV = div and AUTO_START = 0 in one write: only AUTO_START changes
    protected task write_in_run(int p);
      bit [31:0] d = regs.port_rw[p];
      int st;
      d[10:4] = div;
      d[2] = 0;
      write_word(p, d, " (in Run: RUN_DIV and AUTO_START)");
      read_word(p, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk("RTR-PORT-006", d[10:4] == 19 && d[2] == 0,
          $sformatf("port %0d after a write in Run: RUN_DIV %0d (expected 19), AUTO_START %0d (expected 0)",
                    p, d[10:4], d[2])));
      write_word(p, regs.port_rw[p] | 32'h4, " (AUTO_START = 1)");
    endtask

    protected task change_rate(int p);
      bit [31:0] d;
      int st;
      realtime exp = 1s / (200.0e6 / (div + 1));
      set_link_disable(p, 1);
      sync_links();
      d = regs.port_rw[p];
      d[10:4] = div;
      write_word(p, d, " (RUN_DIV, link disabled)");
      read_word(p, d, st);
      if (st == RMAP_ST_OK)
        void'(rtr_reqs::chk("RTR-PORT-006", d[10:4] == div,
          $sformatf("port %0d RUN_DIV written outside Run: %0d, expected %0d", p, d[10:4], div)));

      clear_dut_bit_stats();
      set_link_disable(p, 0);
      wait (probe.link_run[p] === 1);
      check_port_bit_period(p, "RTR-PORT-003", "from link start to Run", 100ns, bit_tol);
      restore_links();
      // the bit in progress when the DUT enters Run still ends at 10 Mb/s,
      // and the new rate crosses into clk_tx first
      #(1us);
      clear_dut_bit_stats();
      #(50us);
      check_port_bit_period(p, "RTR-PORT-004", $sformatf("in Run with RUN_DIV %0d", div), exp, bit_tol);
    endtask

    // RTR-PORT-005: packets both ways through the fast port
    protected task traffic(int p);
      fork
        repeat (10) begin
          bit [7:0] payload[$];
          rand_bytes($urandom_range(100, 1), payload);
          send_to(1, 8'(p), payload);
        end
        repeat (10) begin
          bit [7:0] payload[$];
          rand_bytes($urandom_range(100, 1), payload);
          send_to(p, 8'h01, payload);
        end
      join
      wait_traffic(2ms);
      check_no_dut_link_errors();
    endtask
  endclass

  /// Every port sends to port 1 at once, and port 1's partner stops granting
  /// credit for a while:
  ///   RTR-ARB-001  round-robin between the inputs
  ///   RTR-ARB-003  an input waiting for the output is served within N
  ///                packets from the others
  ///   RTR-RTE-021  the full output FIFO stalls the inputs, nothing is lost
  ///                (scoreboard and router_sva)
  class router_hotspot_test extends router_base_test;
    int unsigned n_per_port = 15;
    int unsigned max_len = 100;
    int hot = 1;

    function new(router_env env);
      super.new(env, "router_hotspot_test");
      test_timeout = 50ms;
    endfunction

    virtual task body();
      bring_up();
      for (int p = 1; p <= n_ports; p++) begin
        automatic int from = p;
        fork
          repeat (n_per_port) begin
            bit [7:0] payload[$];
            rand_bytes($urandom_range(max_len, 1), payload);
            send_to(from, 8'(hot), payload);
          end
        join_none
      end
      fork
        begin
          #(200us);
          env.port[hot].partner.auto_fct = 0;
          #(300us);
          env.port[hot].partner.auto_fct = 1;
        end
      join_none
      wait fork;
      wait_traffic(10ms);
      check_fairness();
      check_no_dut_link_errors();
    endtask

    // Over the packets out of the hot port while every input still had one
    // waiting (until the first input is done), no input goes more than N
    // packets without a turn
    protected function void check_fairness();
      int seq[$] = env.sb.delivered_from[hot];
      int count[int];
      int last[int];
      int end_idx = seq.size();
      int worst = 0, worst_in = 0;
      foreach (seq[i]) begin
        count[seq[i]] = count.exists(seq[i]) ? count[seq[i]] + 1 : 1;
        if (count[seq[i]] == n_per_port) begin
          end_idx = i;
          break;
        end
      end
      for (int p = 1; p <= n_ports; p++) last[p] = -1;
      for (int i = 0; i < end_idx; i++) begin
        int gap = i - last[seq[i]] - 1;
        if (gap > worst) begin
          worst = gap;
          worst_in = seq[i];
        end
        last[seq[i]] = i;
      end
      void'(rtr_reqs::chk("RTR-ARB-003", end_idx > 0 && worst <= n_ports,
        $sformatf("hot port %0d, first %0d packets: input %0d waited %0d packets, at most %0d allowed",
                  hot, end_idx, worst_in, worst, n_ports)));
    endfunction
  endclass

  /// Everything at once for run_time (+RUN_US=<n> sets it in us), with a
  /// random routing table, while links drop at random:
  ///   - every port sends packets: path to any port (itself too), logical
  ///     through the table, invalid headers, lone end markers; lengths
  ///     around the 64-entry FIFOs, 1 in 10 ended by an EEP
  ///   - one port at a time sends a time-code, mostly the next valid one
  ///   - RMAP writes and reads through port 1; now and then TC_EN flips
  ///   - every 200 to 600 us a random port other than 1 gets a parity, ESC
  ///     or disconnect fault
  /// The scoreboard, router_sva and the coverage do the checking. With
  /// today's RTL, logical routing is an XFAIL (RTR-REG-021).
  class router_random_test extends router_base_test;
    realtime run_time = 5ms;
    bit stop;
    bit tc_hold;    // no time-codes while TC_EN changes
    // A time-code and a fault on its port at the same time: the receiver
    // only trusts a character once the next one's parity checks, so the
    // router may drop the time-code the monitor saw. Faults wait for this.
    bit tc_busy;
    bit faulting[];
    bit [7:0] las[$];

    function new(router_env env);
      int us;
      super.new(env, "router_random_test");
      if ($value$plusargs("RUN_US=%d", us)) run_time = us * 1us;
      test_timeout = run_time + 30ms;
    endfunction

    virtual task body();
      bring_up();
      env.sb.late_routing_ok = 1;
      // a reply can wait behind a long packet from every other input
      rmap.reply_slack = n_ports * 400us;
      faulting = new[n_ports + 1];
      routing_table();

      for (int p = 1; p <= n_ports; p++) begin
        automatic int from = p;
        fork
          stream(from);
        join_none
      end
      fork
        timecodes();
        faults();
        rmap_traffic();
      join_none
      #(run_time);
      stop = 1;
      wait fork;
      restore_links();
      wait_traffic(5ms);
    endtask

    // up to 16 logical addresses, 3 in 4 with a valid entry to a random port
    protected task routing_table();
      int n = (2 * n_ports + 2 < 16) ? 2 * n_ports + 2 : 16;
      for (int i = 0; i < n; i++) begin
        bit [7:0] la = 8'h41 + 8'(i); // 0x40 is the RMAP master's initiator address
        las.push_back(la);
        if ($urandom_range(3) != 0) set_route(la, $urandom_range(n_ports, 1), $urandom_range(1));
      end
    endtask

    protected task stream(int from);
      while (!stop) begin
        bit [7:0] payload[$];
        bit [7:0] hdr;
        bit empty;
        int unsigned len;
        bit eep = $urandom_range(9) == 0;
        randcase
          10: len = $urandom_range(3);
          50: len = $urandom_range(62, 4);
          15: len = $urandom_range(66, 63); // around the FIFO depth
          20: len = $urandom_range(150, 67);
          5:  len = $urandom_range(300, 151);
        endcase
        randcase
          62: hdr = 8'($urandom_range(n_ports, 1));
          25: hdr = las[$urandom_range(las.size() - 1)];
          10: hdr = (n_ports < 31 && $urandom_range(1)) ? 8'($urandom_range(31, n_ports + 1)) : 8'hFF;
          3:  empty = 1;
        endcase
        if (empty) begin
          env.port[from].send_packet(payload, eep);
        end
        else begin
          rand_bytes(len, payload);
          send_to(from, hdr, payload, eep);
        end
        #($urandom_range(20) * 1us);
      end
    endtask

    // one at a time, from a port in Run: mostly the next valid time-code
    protected task timecodes();
      while (!stop) begin
        int p = $urandom_range(n_ports, 1);
        bit [7:0] v;
        spw_char c;
        #($urandom_range(60, 20) * 1us);
        if (faulting[p] || !link_up(p) || tc_hold) continue;
        v = ($urandom_range(9) != 0) ? 8'(6'(env.sb.tc_reg + 1)) : 8'($urandom_range(63));
        c = new(SPW_CHAR_TIMECODE, v);
        tc_busy = 1;
        env.port[p].tx.send(c);
        #(2us); // the next character's parity confirms it
        tc_busy = 0;
      end
    endtask

    // The rest of a packet cut by the fault is dropped from the partner's
    // queue: sent after the link is back, it would be a new packet
    protected task faults();
      while (!stop) begin
        int p;
        realtime t_end;
        #($urandom_range(600, 200) * 1us);
        if (stop) break;
        p = $urandom_range(n_ports, 2);
        faulting[p] = 1;
        wait (!tc_busy);
        inject_fault(p, fault_e'($urandom_range(3)));
        while (env.port[p].partner.link_is_up()) @(posedge probe.clk_sys);
        env.port[p].tx.flush();
        // usually about 21 us; a restart can be knocked back, e.g. by a
        // time-code from the DUT that reaches the partner in Connecting
        t_end = $realtime + 1ms;
        while (!link_up(p) && $realtime < t_end) @(posedge probe.clk_sys);
        if (!link_up(p)) tb_log::fatal(name, $sformatf("port %0d not back in Run 1ms after its fault", p));
        if ($realtime > t_end - 900us)
          tb_log::warning(name, $sformatf("port %0d took %0t to come back after its fault", p, $realtime - (t_end - 1ms)));
        env.port[p].partner.report_errors = 1;
        faulting[p] = 0;
      end
    endtask

    protected task rmap_traffic();
      while (!stop) begin
        #($urandom_range(200, 50) * 1us);
        randcase
          4: check_write('h106, $urandom(), "RTR-CFG-010", " (GENERAL_PURPOSE)");
          3: check_read('h109);
          1: begin
            // the model takes the new TC_EN with the reply: let the last
            // time-code through first, and send none until the write is done
            tc_hold = 1;
            #(10us);
            check_write('h107, 32'(!regs.tc_en), "RTR-CFG-010", " (TC_EN)");
            tc_hold = 0;
          end
        endcase
      end
      if (!regs.tc_en) check_write('h107, 1, "RTR-CFG-010", " (TC_EN back on)");
    endtask
  endclass

  /// The test named by +TEST=
  function automatic router_base_test create_test(string name, router_env env);
    router_link_up_test t_link_up;
    router_reg_reset_test t_reg_reset;
    router_reg_access_test t_reg_access;
    router_path_test t_path;
    router_logical_test t_logical;
    router_discard_test t_discard;
    router_tc_test t_tc;
    router_link_drop_test t_link_drop;
    router_port_error_test t_port_error;
    router_run_div_test t_run_div;
    router_hotspot_test t_hotspot;
    router_random_test t_random;
    case (name)
      "router_link_up_test": begin t_link_up = new(env); return t_link_up; end
      "router_reg_reset_test": begin t_reg_reset = new(env); return t_reg_reset; end
      "router_reg_access_test": begin t_reg_access = new(env); return t_reg_access; end
      "router_path_test": begin t_path = new(env); return t_path; end
      "router_logical_test": begin t_logical = new(env); return t_logical; end
      "router_discard_test": begin t_discard = new(env); return t_discard; end
      "router_tc_test": begin t_tc = new(env); return t_tc; end
      "router_link_drop_test": begin t_link_drop = new(env); return t_link_drop; end
      "router_port_error_test": begin t_port_error = new(env); return t_port_error; end
      "router_run_div_test": begin t_run_div = new(env); return t_run_div; end
      "router_hotspot_test": begin t_hotspot = new(env); return t_hotspot; end
      "router_random_test": begin t_random = new(env); return t_random; end
      default: return null;
    endcase
  endfunction
endpackage
