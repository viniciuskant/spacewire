package codec_tests_pkg;
  import spw_defines_pkg::*;
  import tb_log_pkg::*;
  import spw_link_pkg::*;
  import host_pkg::*;
  import codec_env_pkg::*;

  /// Base of every codec test. codec_top builds the env, creates the test
  /// with create_test(), calls configure() before the env starts, runs
  /// body() under a watchdog of test_timeout, then final_checks().
  virtual class codec_base_test;
    string name;
    codec_env env;
    virtual spw_host_if host_vif;

    // a hung test fails instead of running forever
    realtime test_timeout = 10ms;

    function new(codec_env env, string name);
      this.env = env;
      this.name = name;
      host_vif = env.host.vif;
    endfunction

    // knobs of the env, before it starts
    virtual function void configure();
    endfunction

    pure virtual task body();

    virtual function void final_checks();
    endfunction

    // Returns 0 if the link did not come up in tmo. Up means both ends are
    // in Run: the DUT drops time-codes it gets before Run, and it can get
    // there a character after the partner.
    protected task wait_link_up(realtime tmo, output bit ok);
      fork
        begin
          fork
            wait (env.ds.link_up() && host_vif.o_link_run === 1);
            #(tmo);
          join_any
          disable fork;
        end
      join
      ok = env.ds.link_up() && host_vif.o_link_run === 1;
      if (!ok)
        tb_log::error(name, $sformatf("link not up %0t after the start of the test: partner in %s, DUT o_link_run=%b",
                                      tmo, env.ds.partner.state.name(), host_vif.o_link_run));
    endtask

    // the DUT pulses o_link_error for every fault it sees in Run
    protected function void check_no_dut_link_errors();
      if (env.hmon.link_errors != 0)
        tb_log::error(name, $sformatf("DUT reported %0d link errors", env.hmon.link_errors));
    endfunction

    // returns the time reset was released
    protected task wait_reset_done(output realtime t);
      wait (host_vif.rst_n === 1);
      t = $realtime;
    endtask
  endclass

  typedef class codec_smoke_watcher;

  /// Leaves the partner silent and checks what the DUT does on its own after
  /// reset: ErrorReset (6.4us) -> ErrorWait (12.8us) -> Ready -> Started,
  /// where it may only send NULLs, then back to ErrorReset after 12.8us
  /// without a NULL from the partner.
  class codec_smoke_test extends codec_base_test;
    // slack for the CDC and for a NULL being 8 bits long
    realtime tolerance = 2us;
    realtime run_time = 80us;

    realtime t_reset;
    realtime t_null[$]; // first NULL of each burst
    bit in_burst;
    spw_char last_char; // not checked until the next one arrives

    function new(codec_env env);
      super.new(env, "codec_smoke_test");
    endfunction

    virtual function void configure();
      codec_smoke_watcher w = new(this);
      env.ds.partner.passive = 1;
      env.ds.rx_from_dut.listeners.push_back(w);
    endfunction

    virtual task body();
      wait_reset_done(t_reset);
      #(run_time);
    endtask

    // A burst starts with the first character after the DUT's TX was idle.
    // The last character of a burst is not checked: the link reset that ends
    // the burst can cut it short, and the transition to D = S = 0 then reads
    // as one more 0 bit (an ESC cut after 3 bits looks like an EEP).
    function void dut_char(spw_char c);
      if (!in_burst) begin
        in_burst = 1;
        t_null.push_back($realtime);
        tb_log::info("SMOKE", $sformatf("DUT started sending at %0t", $realtime), LOG_LOW);
      end
      if (last_char != null) check_char(last_char);
      last_char = c;
    endfunction

    function void dut_idle();
      if (in_burst)
        tb_log::info("SMOKE", $sformatf("DUT went idle at %0t", $realtime), LOG_LOW);
      if (last_char != null && last_char.typ != SPW_CHAR_NULL)
        tb_log::info("SMOKE", $sformatf("last character of the burst was cut by the link reset, not checked: %s",
                                        last_char.str()), LOG_LOW);
      in_burst = 0;
      last_char = null;
    endfunction

    protected function void check_char(spw_char c);
      if (c.typ != SPW_CHAR_NULL || c.err != SPW_ERR_NONE)
        tb_log::error("SMOKE", $sformatf("DUT sent %s, but only NULLs are allowed before it receives a NULL", c.str()));
    endfunction

    virtual function void final_checks();
      realtime exp_first = SPW_T_ERR_RST_DWELL + SPW_T_ERR_WAIT_DWELL;
      // Started timeout, then ErrorReset and ErrorWait again
      realtime exp_period = SPW_T_STARTED_TIMEOUT + SPW_T_ERR_RST_DWELL + SPW_T_ERR_WAIT_DWELL;

      if (t_null.size() == 0) begin
        tb_log::error("SMOKE", $sformatf("DUT sent nothing in %0t after reset", run_time));
        return;
      end

      check_time("first NULL after reset", t_null[0] - t_reset, exp_first);
      for (int i = 1; i < t_null.size(); i++)
        check_time($sformatf("NULL burst %0d to %0d", i - 1, i), t_null[i] - t_null[i-1], exp_period);
    endfunction

    protected function void check_time(string what, realtime got, realtime exp);
      if (got < exp - tolerance || got > exp + tolerance)
        tb_log::error("SMOKE", $sformatf("%s: %0.2fus, expected %0.2fus +- %0.2fus",
                                         what, got / 1us, exp / 1us, tolerance / 1us));
      else
        tb_log::info("SMOKE", $sformatf("%s: %0.2fus (expected %0.2fus)", what, got / 1us, exp / 1us), LOG_LOW);
    endfunction
  endclass

  /// What the DUT sends, for codec_smoke_test
  class codec_smoke_watcher extends spw_char_listener;
    codec_smoke_test t;

    function new(codec_smoke_test t);
      this.t = t;
    endfunction

    virtual function void on_char(bit from_dut, spw_char c);
      if (from_dut) t.dut_char(c);
    endfunction

    virtual function void on_idle(bit from_dut);
      if (from_dut) t.dut_idle();
    endfunction
  endclass

  /// Brings the link up with the partner and checks it stays up
  class codec_link_up_test extends codec_base_test;
    realtime hold_time = 200us;

    function new(codec_env env);
      super.new(env, "codec_link_up_test");
    endfunction

    virtual task body();
      bit ok;
      realtime t_reset;
      wait_reset_done(t_reset);
      wait_link_up(100us, ok);
      if (ok) begin
        tb_log::info(name, $sformatf("link up %0.2fus after reset", (env.ds.partner.t_link_up - t_reset) / 1us), LOG_LOW);
        #(hold_time);
        check_no_dut_link_errors();
        if (env.ds.partner.link_ups != 1 || !env.ds.link_up() || host_vif.o_link_run !== 1)
          tb_log::error(name, $sformatf("link did not stay up for %0t: %0d link ups, partner in %s",
                                        hold_time, env.ds.partner.link_ups, env.ds.partner.state.name()));
      end
    endtask
  endclass

  /// Random packets and time-codes in both directions at once, with random
  /// backpressure on the host RX buffer to exercise flow control
  class codec_packet_test extends codec_base_test;
    realtime traffic_timeout = 3ms;
    int unsigned max_len = 64;

    function new(codec_env env);
      super.new(env, "codec_packet_test");
    endfunction

    virtual function void configure();
      env.host.rx_read_pct = $urandom_range(100, 5);
      tb_log::info(name, $sformatf("rx_read_pct=%0d", env.host.rx_read_pct), LOG_LOW);
    endfunction

    virtual task body();
      bit ok;
      wait_link_up(100us, ok);
      if (!ok) return;

      fork
        begin
          fork
            host_packets($urandom_range(30, 5));
            host_timecodes($urandom_range(20, 5));
            partner_packets($urandom_range(30, 5));
            partner_timecodes($urandom_range(20, 5));
          join
        end
        begin
          #(traffic_timeout);
          tb_log::error(name, $sformatf("traffic not done after %0t: partner has %0d credit from the DUT",
                                        traffic_timeout, env.ds.partner.tx_credit));
        end
      join_any
      disable fork;

      env.sb.wait_drained(500us);
      check_no_dut_link_errors();
      if (env.ds.partner.link_ups != 1)
        tb_log::error(name, $sformatf("link went down during the test (%0d link ups)", env.ds.partner.link_ups));
    endtask

    protected task host_packets(int num);
      repeat (num) env.host.send_packet(host_packet::random(max_len));
      tb_log::info(name, $sformatf("host wrote %0d packets", num), LOG_LOW);
    endtask

    // The codec holds one time-code and drops a tick that comes while it is
    // still sending the previous one, so the gap leaves room for one: a
    // time-code is 14 bits, 1.4 us at 10 Mbit/s
    protected task host_timecodes(int num);
      repeat (num) begin
        #($urandom_range(5000, 3000) * 1ns);
        env.host.send_timecode($urandom());
      end
      tb_log::info(name, $sformatf("host wrote %0d time-codes", num), LOG_LOW);
    endtask

    // one character at a time, so the partner's time-codes can go in the
    // middle of a packet
    protected task partner_packets(int num);
      repeat (num) begin
        spw_char c;
        repeat ($urandom_range(max_len)) begin
          c = new(SPW_CHAR_DATA, $urandom());
          env.ds.tx.send(c);
        end
        c = new(($urandom_range(9) == 0) ? SPW_CHAR_EEP : SPW_CHAR_EOP);
        env.ds.tx.send(c);
      end
      tb_log::info(name, $sformatf("partner sent %0d packets", num), LOG_LOW);
    endtask

    protected task partner_timecodes(int num);
      repeat (num) begin
        spw_char c;
        #($urandom_range(2000) * 1ns);
        c = new(SPW_CHAR_TIMECODE, $urandom());
        env.ds.tx.send(c);
      end
      tb_log::info(name, $sformatf("partner sent %0d time-codes", num), LOG_LOW);
    endtask
  endclass

  /// The test named by +TEST=
  function automatic codec_base_test create_test(string name, codec_env env);
    codec_smoke_test t_smoke;
    codec_link_up_test t_link_up;
    codec_packet_test t_packet;
    case (name)
      "codec_smoke_test": begin t_smoke = new(env); return t_smoke; end
      "codec_link_up_test": begin t_link_up = new(env); return t_link_up; end
      "codec_packet_test": begin t_packet = new(env); return t_packet; end
      default: return null;
    endcase
  endfunction

endpackage
