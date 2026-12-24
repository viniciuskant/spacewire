`ifndef N_PORTS
`define N_PORTS 4
`endif

/// Testbench top for rtl/top/sw_top.sv: a link partner on every SpaceWire
/// port. Build with +define+N_PORTS=<n> (2 to 31), run with +TEST=<name>.
/// Other plusargs: +VERBOSITY=LOW|MEDIUM|HIGH, +RMAP_TRACE (configuration port
/// and RMAP target activity).
module router_top;
  import tb_log_pkg::*;
  import rtr_req_pkg::*;
  import rmap_pkg::*;
  import router_env_pkg::*;
  import router_tests_pkg::*;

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
    .o_S (s_out),
    
    .i_test_mode(1'b0),
    .i_test_clk(1'b0)
  );

  // one D/S interface per port, collected in vifs[] for the env
  virtual spw_serial_if vifs[1:N_PORTS];
  int n_vifs = 0;

  for (genvar p = 1; p <= N_PORTS; p++) begin : g_port
    spw_serial_if sif ();

    assign d_in[p] = sif.din;
    assign s_in[p] = sif.sin;
    assign sif.dout = d_out[p];
    assign sif.sout = s_out[p];

    initial begin
      vifs[p] = sif;
      n_vifs++;
    end
  end

  // +RMAP_TRACE: what crosses the configuration port and the RMAP target's
  // state, to see where a command is lost
  bit rmap_trace;
  initial rmap_trace = $test$plusargs("RMAP_TRACE");
  always @(posedge clk_sys) if (rmap_trace && rst_n) begin
    if (dut.u_port0.spw_rx_valid && dut.u_port0.spw_rx_ready)
      $display("%0t TRACE   port 0 in  %03h", $realtime, dut.u_port0.spw_rx_data);
    if (dut.u_port0.spw_rx_valid && !dut.u_port0.spw_rx_ready)
      $display("%0t TRACE   port 0 in  %03h held: RMAP RX FIFO full", $realtime, dut.u_port0.spw_rx_data);
    if (dut.u_port0.u_rmap.rx_valid)
      $display("%0t TRACE   RMAP rx    %03h in %s", $realtime, dut.u_port0.u_rmap.rx_data,
               dut.u_port0.u_rmap.state.name());
    if (dut.u_port0.u_rmap.state != dut.u_port0.u_rmap.next_state)
      $display("%0t TRACE   RMAP state %s -> %s (crc %02h, error %0h, no reply %0b)", $realtime,
               dut.u_port0.u_rmap.state.name(), dut.u_port0.u_rmap.next_state.name(),
               dut.u_port0.u_rmap.rx_crc_reg, dut.u_port0.u_rmap.rx_error_code_reg,
               dut.u_port0.u_rmap.no_reply_packet_reg);
    if (dut.u_port0.spw_tx_valid && dut.u_port0.spw_tx_ready)
      $display("%0t TRACE   port 0 out %03h", $realtime, dut.u_port0.spw_tx_data);
  end

`ifdef SAIF
  // +define+SAIF (make ... SAIF=1): switching activity of the DUT for power
  // estimation in synthesis, from the moment every link is in Run to the end
  // of the test; the file is +SAIF_FILE=<name>
  string saif_file;
  initial begin
    if (!$value$plusargs("SAIF_FILE=%s", saif_file)) saif_file = "router.saif";
    $set_gate_level_monitoring("rtl_on", "sv", "mda");
    $set_toggle_region(router_top.dut);
    wait (rst_n && &dut.link_run_codec);
    tb_log::info("TOP", $sformatf("SAIF: toggle counting starts, file %s", saif_file), LOG_LOW);
    $toggle_start();
  end
`endif

  router_probe_if probe (.clk_sys(clk_sys));
  assign probe.rstn = rst_n;
  assign probe.sys_rstn = dut.sys_rstn;
  assign probe.link_run = 31'(dut.link_run_codec);
  assign probe.link_error = 31'(dut.link_error);

  initial begin
    string test_name;
    router_env env;
    router_base_test test;

    tb_log::init();
    rtr_reqs::init_pending();
    if (!$value$plusargs("TEST=%s", test_name)) test_name = "router_link_up_test";

    wait (n_vifs == N_PORTS);
    env = new(N_PORTS, probe);
    for (int p = 1; p <= N_PORTS; p++) env.add_port(p, vifs[p]);

    test = create_test(test_name, env);
    if (test == null) tb_log::fatal("TOP", $sformatf("unknown test %s", test_name));
    tb_log::info("TOP", $sformatf("running %s with %0d ports", test_name, N_PORTS), LOG_LOW);

    env.start();
    fork
      test.body();
      begin
        #(test.test_timeout);
        tb_log::error("TOP", $sformatf("%s did not finish in %0t", test_name, test.test_timeout));
      end
    join_any
    disable fork;

    env.final_checks();
    dut.u_sva.report_checks(); // router_sva, bound into sw_top
    rtr_reqs::report();
`ifdef SAIF
    $toggle_stop();
    $toggle_report(saif_file, 1.0e-12, "router_top.dut"); // times in the file are in ps
`endif
    tb_log::summary();
    $finish;
  end

endmodule
