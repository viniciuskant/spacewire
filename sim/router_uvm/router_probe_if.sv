/// White-box view of sw_top for the testbench. sw_top has no status outputs
/// (RTR-GEN-003), so router_top fills this in with hierarchical references.
/// Port p is on bit p; bits above N_PORTS are 0.
interface router_probe_if (input logic clk_sys);
  logic rstn;          // reset input of sw_top
  logic sys_rstn;      // after the clk_sys reset synchronizer
  logic [31:1] link_run;
  logic [31:1] link_error; // codec o_link_error pulses
endinterface
