import uvm_pkg::*;
`include "uvm_macros.svh"

`ifndef N_PORTS
`define N_PORTS 4
`endif

/// Testbench top for rtl/top/sw_top.sv: one DS agent per SpaceWire port
/// plays the far end of the link. Build with +define+N_PORTS=<n> (2 to 31).
module router_top;
  localparam int N_PORTS = `N_PORTS;

  logic clk_sys = 0;
  logic clk_tx = 0;
  logic rst_n = 0;

  always #10ns clk_sys = ~clk_sys;  // 50 MHz
  initial begin
    repeat (10) @(posedge clk_sys);
    rst_n <= 1;
  end
  initial begin
    #($urandom_range(0, 4)) // random phase for the TX clock
    forever #2.5ns clk_tx = ~clk_tx; // 200 MHz
  end

  logic [N_PORTS:1] d_in, s_in, d_out, s_out;

  sw_top #(
    .N_PORTS(N_PORTS)
  ) dut (
    .clk_sys (clk_sys),
    .clk_tx (clk_tx),
    .rstn (rst_n),

    .i_D (d_in),
    .i_S (s_in),
    .o_D (d_out),
    .o_S (s_out)
  );

  for (genvar p = 1; p <= N_PORTS; p++) begin : g_port
    spw_serial_if sif ();

    assign d_in[p] = sif.din;
    assign s_in[p] = sif.sin;
    assign sif.dout = d_out[p];
    assign sif.sout = s_out[p];

    initial uvm_config_db #(virtual spw_serial_if)::set(null, $sformatf("uvm_test_top.env0.port%0d.*", p), "vif", sif);
  end

  router_probe_if probe (.clk_sys(clk_sys));
  assign probe.rstn = rst_n;
  assign probe.sys_rstn = dut.sys_rstn;
  assign probe.link_run = 31'(dut.link_run_codec);
  assign probe.link_error = 31'(dut.link_error);

  initial begin
    uvm_config_db #(int)::set(null, "uvm_test_top*", "n_ports", N_PORTS);
    uvm_config_db #(virtual router_probe_if)::set(null, "uvm_test_top*", "probe", probe);
    run_test();
  end

endmodule
