package router_env_pkg;
  import uvm_pkg::*;
  import ds_agent_pkg::*;
  `include "uvm_macros.svh"

  /// One DS agent per SpaceWire port of sw_top. port[p] plays the far end
  /// of DUT port p; port[0] is null, since port 0 is internal.
  ///
  /// Needs from uvm_config_db: "n_ports" (int) and "probe"
  /// (virtual router_probe_if). Each agent takes its own "vif".
  class router_env extends uvm_env;
    `uvm_component_utils(router_env)

    int n_ports;
    ds_agent port[];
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
      dut_link_errors = new[n_ports + 1];
      for (int p = 1; p <= n_ports; p++)
        port[p] = ds_agent::type_id::create($sformatf("port%0d", p), this);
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
