package router_env_pkg;
  import tb_log_pkg::*;
  import spw_link_pkg::*;
  import spw_pkt_pkg::*;
  import rmap_pkg::*;
  import router_reg_pkg::*;
  import router_sb_pkg::*;
  import router_cov_pkg::*;

  /// Everything around sw_top. port[p] plays the far end of DUT port p;
  /// index 0 is unused, since port 0 is internal.
  ///
  ///   port[p] characters --> pmon[p] --> packets and time-codes, both directions
  ///   pmon[*] packets --> rmap (replies from the DUT)
  ///                   --> sb (every other packet, both directions)
  ///   regs: register map mirror, kept by the tests; sb routes by its table
  class router_env;
    int n_ports;
    virtual router_probe_if probe;
    spw_port port[];
    spw_pkt_monitor pmon[];
    rmap_master rmap;
    router_reg_model regs;
    router_scoreboard sb; // built by start(), once every port is added
    router_cov cov;

    // codec o_link_error pulses seen per DUT port
    int unsigned dut_link_errors[];

    function new(int n_ports, virtual router_probe_if probe);
      this.n_ports = n_ports;
      this.probe = probe;
      port = new[n_ports + 1];
      pmon = new[n_ports + 1];
      dut_link_errors = new[n_ports + 1];
      rmap = new();
      rmap.ports = new[n_ports + 1];
      regs = new(n_ports);
      cov = new(n_ports);
    endfunction

    /// Builds port p on its D/S interface. Call for every port before start().
    function void add_port(int p, virtual spw_serial_if vif);
      port[p] = new(p, vif);
      pmon[p] = new(port[p]);
      pmon[p].listeners.push_back(rmap);
      rmap.ports[p] = port[p];
    endfunction

    task start();
      for (int p = 1; p <= n_ports; p++)
        if (port[p] == null) tb_log::fatal("ENV", $sformatf("port %0d was not added", p));
      sb = new(n_ports, regs, rmap, port, probe, cov);
      for (int p = 1; p <= n_ports; p++) begin
        pmon[p].listeners.push_back(sb);
        port[p].run();
        pmon[p].run();
      end
      sb.run();
      fork
        count_link_errors();
      join_none
    endtask

    /// End of test: packets the DUT sent that nobody waited for
    function void final_checks();
      rmap.flush_unexpected();
      sb.final_checks();
      cov.report();
    endfunction

    protected task count_link_errors();
      forever begin
        @(posedge probe.clk_sys);
        if (probe.sys_rstn !== 1) continue;
        for (int p = 1; p <= n_ports; p++)
          if (probe.link_error[p] === 1) dut_link_errors[p]++;
      end
    endtask
  endclass

endpackage
