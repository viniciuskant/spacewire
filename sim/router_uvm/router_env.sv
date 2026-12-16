package router_env_pkg;
  import uvm_pkg::*;
  import ds_agent_pkg::*;
  import spw_pkt_pkg::*;
  import rmap_pkg::*;
  import router_reg_pkg::*;
  `include "uvm_macros.svh"

  /// One DS agent per SpaceWire port of sw_top. port[p] plays the far end
  /// of DUT port p; port[0] is null, since port 0 is internal.
  ///
  ///   port[p] chars --> pmon[p] --> packets and time-codes, both directions
  ///   pmon[*] packets from the DUT --> rmap (replies)
  ///   regs: register map mirror, kept by the tests
  ///
  /// Needs from uvm_config_db: "n_ports" (int) and "probe"
  /// (virtual router_probe_if). Each agent takes its own "vif".
  class router_env extends uvm_env;
    `uvm_component_utils(router_env)

    int n_ports;
    ds_agent port[];
    spw_pkt_monitor pmon[];
    rmap_master rmap;
    router_reg_model regs;
    virtual router_probe_if probe;

    // codec o_link_error pulses seen per DUT port
    int unsigned dut_link_errors[];

    function new(string name = "router_env", uvm_component parent = null);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db #(int)::get(this, "", "n_ports", n_ports))
        `uvm_fatal(get_type_name(), "Didn't get n_ports")
      if (!uvm_config_db #(virtual router_probe_if)::get(this, "", "probe", probe))
        `uvm_fatal(get_type_name(), "Didn't get handle to virtual interface router_probe_if")

      port = new[n_ports + 1];
      pmon = new[n_ports + 1];
      dut_link_errors = new[n_ports + 1];
      for (int p = 1; p <= n_ports; p++) begin
        port[p] = ds_agent::type_id::create($sformatf("port%0d", p), this);
        pmon[p] = spw_pkt_monitor::type_id::create($sformatf("pmon%0d", p), this);
        pmon[p].port = p;
      end
      rmap = rmap_master::type_id::create("rmap", this);
      regs = router_reg_model::type_id::create("regs");
      regs.init(n_ports);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      rmap.sqr = new[n_ports + 1];
      for (int p = 1; p <= n_ports; p++) begin
        port[p].rx_decoder.char_ap.connect(pmon[p].to_dut_imp);
        port[p].tx_decoder.char_ap.connect(pmon[p].from_dut_imp);
        pmon[p].partner = port[p].partner;
        pmon[p].pkt_ap.connect(rmap.analysis_export);
        rmap.sqr[p] = port[p].s0;
      end
    endfunction

    virtual task run_phase(uvm_phase phase);
      forever begin
        @(posedge probe.clk_sys);
        if (probe.sys_rstn !== 1) continue;
        for (int p = 1; p <= n_ports; p++)
          if (probe.link_error[p] === 1) dut_link_errors[p]++;
      end
    endtask

  endclass
endpackage
