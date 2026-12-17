`ifndef N_PORTS
`define N_PORTS 4
`endif

/// Testbench top for rtl/top/sw_top.sv: a link partner on every SpaceWire
/// port. Build with +define+N_PORTS=<n> (2 to 31), run with +TEST=<name>.
/// Other plusargs: +VERBOSITY=LOW|MEDIUM|HIGH, +RMAP_CRC_MSB_FIRST.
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
    .o_S (s_out)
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
    if ($test$plusargs("RMAP_CRC_MSB_FIRST")) begin
      rmap_crc::msb_first = 1;
      tb_log::warning("TOP", "+RMAP_CRC_MSB_FIRST: RMAP CRCs use the RTL's MSB-first CRC, not the [RMAP] one");
    end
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
    rtr_reqs::report();
    tb_log::summary();
    $finish;
  end

endmodule
