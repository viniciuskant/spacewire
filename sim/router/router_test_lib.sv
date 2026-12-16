package router_test_lib_pkg;
  import uvm_pkg::*;
  import router_env_pkg::*;
  import rtr_req_pkg::*;
  `include "uvm_macros.svh"

  class router_base_test extends uvm_test;
    `uvm_component_utils(router_base_test)

    router_env env0;
    virtual router_probe_if probe;
    int n_ports;

    function new(string name = "router_base_test", uvm_component parent = null);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      env0 = router_env::type_id::create("env0", this);
      // a hung sequence or monitor fails the test instead of running forever
      uvm_root::get().set_timeout(10ms, 1);

      if (!uvm_config_db #(int)::get(this, "", "n_ports", n_ports))
        `uvm_fatal(get_type_name(), "Didn't get n_ports")
      if (!uvm_config_db #(virtual router_probe_if)::get(this, "", "probe", probe))
        `uvm_fatal(get_type_name(), "Didn't get handle to virtual interface router_probe_if")
      uvm_config_db #(bit)::set(this, "env0.port*", "has_partner", 1);
      rtr_reqs::init_pending();
    endfunction

    virtual function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      rtr_reqs::report();
    endfunction

    // returns the time reset was released
    protected task wait_reset_done(output realtime t);
      wait (probe.rstn === 1);
      t = $realtime;
    endtask

    // Both ends of port p in Run. The DUT can get there a character after
    // the partner.
    protected function bit link_up(int p);
      return env0.port[p].partner.link_is_up() && probe.link_run[p] === 1;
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
                            env0.port[p].partner.state.name(), probe.link_run[p])};
      return s;
    endfunction

    protected function void check_no_dut_link_errors();
      for (int p = 1; p <= n_ports; p++)
        if (env0.dut_link_errors[p] != 0)
          `uvm_error(get_type_name(), $sformatf("DUT port %0d reported %0d link errors", p, env0.dut_link_errors[p]))
    endfunction

    // Checks the DUT's TX bit period on every port since the last clear_bit_stats()
    protected function void check_dut_bit_period(string id, string what, realtime exp, realtime tol);
      for (int p = 1; p <= n_ports; p++) begin
        realtime mn = env0.port[p].m0.bit_min[1];
        realtime mx = env0.port[p].m0.bit_max[1];
        int unsigned n = env0.port[p].m0.bit_cnt[1];
        void'(rtr_reqs::chk(id, n > 0 && mn >= exp - tol && mx <= exp + tol,
          $sformatf("port %0d %s: %0d bits, period %0.2f to %0.2f ns, expected %0.2f +- %0.2f ns",
                    p, what, n, mn / 1ns, mx / 1ns, exp / 1ns, tol / 1ns)));
      end
    endfunction

    protected function void clear_dut_bit_stats();
      for (int p = 1; p <= n_ports; p++) env0.port[p].m0.clear_bit_stats(1);
    endfunction
  endclass

  /// Every port comes up on its own after reset and stays up, at 10 Mb/s:
  ///   RTR-PORT-002  links start without configuration
  ///   RTR-PORT-003  10 Mb/s until Run
  ///   RTR-PORT-004  RUN_DIV resets to 19, so Run is also 10 Mb/s
  class router_link_up_test extends router_base_test;
    `uvm_component_utils(router_link_up_test)

    realtime link_up_tmo = 100us;
    realtime hold_time = 200us;
    realtime bit_10mbps = 100ns;
    realtime bit_tol = 1ns; // the TX bit enable is a whole number of clk_tx cycles

    function new(string name = "router_link_up_test", uvm_component parent = null);
      super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
      bit ok;
      realtime t_reset;
      phase.raise_objection(this);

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
          void'(rtr_reqs::chk("RTR-PORT-002", env0.port[p].partner.link_ups == 1 && link_up(p),
            $sformatf("port %0d stayed in Run for %0t: %0d link ups, partner in %s, DUT link_run=%b",
                      p, hold_time, env0.port[p].partner.link_ups,
                      env0.port[p].partner.state.name(), probe.link_run[p])));
        check_dut_bit_period("RTR-PORT-004", "in Run with RUN_DIV reset value", bit_10mbps, bit_tol);
        check_no_dut_link_errors();
      end

      phase.drop_objection(this);
    endtask
  endclass
endpackage
