/// Testbench top for rtl/codec/codec.sv: a link partner on D/S, a host
/// driver and monitor on the buffer, time-code and link control ports.
/// Run with +TEST=<name>; other plusargs: +VERBOSITY=LOW|MEDIUM|HIGH.
module codec_top;
  import tb_log_pkg::*;
  import codec_env_pkg::*;
  import codec_tests_pkg::*;

  logic clk_system = 0;
  logic clk_ref_tx = 0;
  logic rst_n = 0;

  always #10ns clk_system = ~clk_system;  // 50 MHz
  initial begin
    repeat (10) @(posedge clk_system);
    rst_n <= 1;
  end
  initial begin
    #($urandom_range(0, 4)) // random phase for the TX clock
    forever #2.5ns clk_ref_tx = ~clk_ref_tx; // 200 MHz
  end

  // synchronized resets
  logic sys_rstn, tx_rstn;

  reset_sync u_rst_sys (.i_clk(clk_system), .i_rstn(rst_n), .i_test_mode(1'b0), .o_rstn(sys_rstn));
  reset_sync u_rst_tx  (.i_clk(clk_ref_tx), .i_rstn(rst_n), .i_test_mode(1'b0), .o_rstn(tx_rstn));

  spw_host_if hif (.clk_system(clk_system), .rst_n(sys_rstn));
  spw_serial_if sif ();

  codec dut (
    .i_sys_clk (clk_system),
    .i_tx_clk (clk_ref_tx),
    .i_sys_rstn (sys_rstn),
    .i_tx_rstn (tx_rstn),

    .i_D (sif.din),
    .i_S (sif.sin),
    .o_D (sif.dout),
    .o_S (sif.sout),

    .i_test_mode(1'b0),
    .i_test_clk(1'b0),

    .i_tx_wr (hif.i_tx_wr),
    .i_tx_wdata (hif.i_tx_wdata),
    .o_tx_full (hif.o_tx_full),

    .i_rx_rd (hif.i_rx_rd),
    .o_rx_rdata (hif.o_rx_rdata),
    .o_rx_valid (hif.o_rx_valid),

    .i_tick (hif.i_tick),
    .i_timecode (hif.i_timecode),
    .o_tick (hif.o_tick),
    .o_timecode (hif.o_timecode),

    .i_link_start (hif.i_link_start),
    .i_auto_start (hif.i_auto_start),
    .i_link_disable (hif.i_link_disable),
    .i_run_div (hif.i_run_div),

    .o_link_state (hif.o_link_state),
    .o_link_run (hif.o_link_run),
    .o_link_error (hif.o_link_error)
  );

  initial begin
    string test_name;
    codec_env env;
    codec_base_test test;

    tb_log::init();
    if (!$value$plusargs("TEST=%s", test_name)) test_name = "codec_smoke_test";

    env = new(sif, hif);
    test = create_test(test_name, env);
    if (test == null) tb_log::fatal("TOP", $sformatf("unknown test %s", test_name));
    tb_log::info("TOP", $sformatf("running %s", test_name), LOG_LOW);

    test.configure();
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
    test.final_checks();
    tb_log::summary();
    $finish;
  end

endmodule
