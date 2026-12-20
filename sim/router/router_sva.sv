/// White-box assertions on sw_top, bound into it below. Each one names the
/// requirement it checks; a failure goes through rtr_reqs, so it counts in
/// the requirement table (and is an XFAIL while the requirement is pending).
/// A cover of each assertion's trigger counts how often it was exercised;
/// router_top calls report_checks() at the end, which adds one pass per
/// requirement that was exercised and never failed.
///
/// The ports take sw_top's internal signals by name (.* in the bind).
/// [j][i] on arb_req/arb_gnt is output j, input i.
module router_sva #(
  parameter int N_PORTS = 4
) (
  input logic clk_sys,
  input logic sys_rstn,

  input logic [N_PORTS:0][N_PORTS:0] arb_req,
  input logic [N_PORTS:0][N_PORTS:0] arb_gnt,
  input logic [N_PORTS:0] all_out_wr_en,
  input logic [N_PORTS:0][8:0] all_out_data,
  input logic [N_PORTS:0] all_out_full,
  input logic [N_PORTS:0] ic_wvalid,
  input logic [N_PORTS:0] ic_gnt,
  input logic [N_PORTS:0][$clog2(N_PORTS+1)-1:0] ic_dest,

  input logic [N_PORTS:0] lookup_request,
  input logic [N_PORTS:0] lookup_ready,
  input logic sram_lookup_ren,

  input logic [N_PORTS:1] tc_got,
  input logic [N_PORTS:1][7:0] tc_rx,
  input logic [5:0] tc_reg,

  input logic [N_PORTS:0] link_run
);
  import rtr_req_pkg::*;

  default clocking @(posedge clk_sys); endclocking
  default disable iff (sys_rstn !== 1);

  int unsigned n_act[string]; // per requirement: times an assertion was triggered
  int unsigned n_fail[string];

  function automatic void fail(string id, string msg);
    if (!n_fail.exists(id)) n_fail[id] = 0;
    n_fail[id]++;
    void'(rtr_reqs::chk(id, 0, msg));
  endfunction

  function automatic void act(string id);
    if (!n_act.exists(id)) n_act[id] = 0;
    n_act[id]++;
  endfunction

  function void report_checks();
    foreach (n_act[id])
      if (!n_fail.exists(id))
        void'(rtr_reqs::chk(id, 1, $sformatf("router_sva: held every time, %0d times", n_act[id])));
  endfunction

  // --------------------------------------------------- arbitration, crossbar

  for (genvar j = 0; j <= N_PORTS; j++) begin : g_out
    // RTR-RTE-023: one owner per output, so packets cannot mix
    c_one_owner: cover property (|arb_gnt[j]) act("RTR-RTE-023");
    a_one_owner: assert property ($onehot0(arb_gnt[j]))
      else fail("RTR-RTE-023", $sformatf("output %0d granted to several inputs: %b", j, arb_gnt[j]));

    // RTR-RTE-021: a full output FIFO stalls the input, it is never written
    c_no_overflow: cover property (all_out_wr_en[j]) act("RTR-RTE-021");
    a_no_overflow: assert property (all_out_wr_en[j] |-> !all_out_full[j])
      else fail("RTR-RTE-021", $sformatf("output %0d written while its FIFO is full", j));

    for (genvar i = 0; i <= N_PORTS; i++) begin : g_in
      // RTR-ARB-002: the owner keeps the output until its EOP/EEP is
      // written, or it stops asking
      c_hold: cover property (arb_gnt[j][i] && arb_req[j][i] && !(all_out_wr_en[j] && all_out_data[j][8]))
        act("RTR-ARB-002");
      a_hold: assert property (arb_gnt[j][i] && arb_req[j][i] && !(all_out_wr_en[j] && all_out_data[j][8])
                               |=> arb_gnt[j][i])
        else fail("RTR-ARB-002", $sformatf("output %0d taken from input %0d before its EOP/EEP", j, i));
    end
  end

  for (genvar i = 0; i <= N_PORTS; i++) begin : g_in
    // RTR-RTE-020: an input only writes to the output it owns
    c_write_owned: cover property (ic_wvalid[i]) act("RTR-RTE-020");
    a_write_owned: assert property (ic_wvalid[i] |-> ic_gnt[i] && arb_gnt[ic_dest[i]][i])
      else fail("RTR-RTE-020", $sformatf("input %0d writes to output %0d without owning it", i, ic_dest[i]));

    // RTR-RTE-031: granted within N cycles, the result one cycle later
    c_lookup_time: cover property ($rose(lookup_request[i])) act("RTR-RTE-031");
    a_lookup_time: assert property ($rose(lookup_request[i]) |-> ##[1:N_PORTS+1] lookup_ready[i])
      else fail("RTR-RTE-031", $sformatf("input %0d: no lookup result %0d cycles after its request", i, N_PORTS + 1));
  end

  // RTR-RTE-030: one lookup per cycle
  c_one_lookup: cover property (|lookup_ready) act("RTR-RTE-030");
  a_one_lookup: assert property ($onehot0(lookup_ready))
    else fail("RTR-RTE-030", $sformatf("several lookup results in one cycle: %b", lookup_ready));

  // RTR-MEM-004: no lookup before the RMAP reset sweep is over. The sweep
  // runs in RX_RST_STATE, the first state of RMAP's state_t.
  c_sweep_first: cover property (sram_lookup_ren) act("RTR-MEM-004");
  a_sweep_first: assert property (sram_lookup_ren |-> int'(u_port0.u_rmap.state) != 0)
    else fail("RTR-MEM-004", "routing table lookup during the reset sweep");

  // RTR-RTE-016: port 0 always counts as being in Run
  c_port0_run: cover property ($rose(sys_rstn === 1)) act("RTR-RTE-016");
  a_port0_run: assert property (link_run[0])
    else fail("RTR-RTE-016", "port 0 not in Run");

  // ----------------------------------------------------------- time-codes

  // Broadcast codes received this cycle. Only those with control flags 00
  // are time-codes (RTR-TC-007): the others take no part in choosing the
  // lowest port (RTR-TC-006).
  logic [N_PORTS:1] tc_is_time;
  logic tc_any;        // at least one time-code
  logic tc_several;    // more than one time-code
  logic tc_flagged;    // codes with other flags, and no time-code
  logic [7:0] tc_low;  // the time-code of the lowest port that got one
  logic [7:0] tc_code; // the code of the lowest port that got any
  always_comb begin
    for (int p = 1; p <= N_PORTS; p++) tc_is_time[p] = tc_got[p] && tc_rx[p][7:6] == 2'b00;
    tc_any = |tc_is_time;
    tc_several = !$onehot0(tc_is_time);
    tc_flagged = |tc_got && !tc_any;
    tc_low = '0;
    tc_code = '0;
    for (int p = N_PORTS; p >= 1; p--) begin
      if (tc_is_time[p]) tc_low = tc_rx[p];
      if (tc_got[p]) tc_code = tc_rx[p];
    end
  end

  // RTR-TC-003: every time-code updates the register, valid or not
  c_tc_update: cover property (tc_any && !tc_several) act("RTR-TC-003");
  a_tc_update: assert property (tc_any && !tc_several |=> tc_reg == $past(tc_low[5:0]))
    else fail("RTR-TC-003", $sformatf("time-code register %0d after receiving %0d", tc_reg, $past(tc_low[5:0])));

  // RTR-TC-006: the lowest port wins when several get one in the same cycle
  c_tc_lowest: cover property (tc_any && tc_several) act("RTR-TC-006");
  a_tc_lowest: assert property (tc_any && tc_several |=> tc_reg == $past(tc_low[5:0]))
    else fail("RTR-TC-006", $sformatf("time-code register %0d, lowest port's time-code was %0d",
                                      tc_reg, $past(tc_low[5:0])));

  // RTR-TC-007: control flags other than 00 leave the register alone
  c_tc_flags: cover property (tc_flagged) act("RTR-TC-007");
  a_tc_flags: assert property (tc_flagged |=> tc_reg == $past(tc_reg))
    else fail("RTR-TC-007", $sformatf("time-code register changed from %0d to %0d by code %02h (flags %02b)",
                                      $past(tc_reg), tc_reg, $past(tc_code), $past(tc_code[7:6])));
endmodule

bind sw_top router_sva #(.N_PORTS(N_PORTS)) u_sva (.*);
