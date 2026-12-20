package router_cov_pkg;
  import tb_log_pkg::*;

  // what the header of a packet into the router asks for
  typedef enum {
    HDR_EMPTY,            // EOP/EEP with no packet
    HDR_PATH_CFG,         // path 0, the RMAP target
    HDR_PATH,             // path to another port
    HDR_PATH_SELF,        // path back to the input port
    HDR_PATH_INVALID,     // path N+1..31
    HDR_LOGICAL_KEEP,     // valid entry, header kept
    HDR_LOGICAL_DEL,      // valid entry, header deleted
    HDR_LOGICAL_CFG,      // valid entry to port 0
    HDR_LOGICAL_INVALID,  // no valid entry
    HDR_255
  } hdr_kind_e;

  typedef enum {
    OUT_DELIVERED,  // came out whole
    OUT_CUT,        // came out ended early by an EEP (a link dropped)
    OUT_DISCARDED,  // nothing came out, as predicted
    OUT_LOST        // a link changed state while it was in flight, and nothing came out
  } outcome_e;

  // what the faulted port was doing when its link dropped
  typedef enum { PH_IDLE, PH_RX_PACKET, PH_TX_PACKET, PH_BOTH } fault_phase_e;

  typedef enum { TC_VALID, TC_INVALID, TC_DISABLED } tc_kind_e;

  /// Functional coverage of the router bench. The scoreboard samples
  /// packets, routes and outcomes, the tests sample faults; report() prints
  /// the totals at the end of the run.
  class router_cov;
    int n_ports;

    covergroup cg_packet with function sample(hdr_kind_e kind, int unsigned len, bit eep);
      cp_kind: coverpoint kind;
      // len counts the bytes after the header; 64 is the depth of every FIFO
      cp_len: coverpoint len {
        bins zero = {0};
        bins one = {1};
        bins short_ = {[2:62]};
        bins fifo_edge = {[63:65]};
        bins long_ = {[66:200]};
        bins very_long = {[201:$]};
      }
      cp_eep: coverpoint eep;
      x_kind_len: cross cp_kind, cp_len {
        ignore_bins empty = binsof(cp_kind) intersect {HDR_EMPTY};
        ignore_bins cfg = binsof(cp_kind) intersect {HDR_PATH_CFG, HDR_LOGICAL_CFG};
      }
      x_kind_eep: cross cp_kind, cp_eep {
        ignore_bins cfg = binsof(cp_kind) intersect {HDR_PATH_CFG, HDR_LOGICAL_CFG};
      }
    endgroup

    covergroup cg_route(int n) with function sample(int in_port, int out_port);
      cp_in: coverpoint in_port { bins p[] = {[1:n]}; }
      cp_out: coverpoint out_port { bins p[] = {[1:n]}; }
      x_in_out: cross cp_in, cp_out;
    endgroup

    covergroup cg_outcome with function sample(hdr_kind_e kind, outcome_e outcome);
      cp_kind: coverpoint kind {
        ignore_bins cfg = {HDR_PATH_CFG, HDR_LOGICAL_CFG};
      }
      cp_outcome: coverpoint outcome;
      x_kind_outcome: cross cp_kind, cp_outcome {
        // these never go anywhere
        ignore_bins dropped = binsof(cp_kind) intersect {HDR_EMPTY, HDR_PATH_INVALID, HDR_LOGICAL_INVALID, HDR_255} &&
                              binsof(cp_outcome) intersect {OUT_DELIVERED, OUT_CUT, OUT_LOST};
      }
    endgroup

    covergroup cg_fault with function sample(int fault, fault_phase_e phase);
      cp_fault: coverpoint fault { bins f[] = {[0:3]}; } // router_base_test::fault_e
      cp_phase: coverpoint phase;
      x_fault_phase: cross cp_fault, cp_phase;
    endgroup

    covergroup cg_tc with function sample(tc_kind_e kind);
      cp_kind: coverpoint kind;
    endgroup

    function new(int n_ports);
      this.n_ports = n_ports;
      cg_packet = new();
      cg_route = new(n_ports);
      cg_outcome = new();
      cg_fault = new();
      cg_tc = new();
    endfunction

    function void report();
      tb_log::info("COV", $sformatf("packets %0.1f%%, routes %0.1f%%, outcomes %0.1f%%, faults %0.1f%%, time-codes %0.1f%%",
                                    cg_packet.get_coverage(), cg_route.get_coverage(),
                                    cg_outcome.get_coverage(), cg_fault.get_coverage(),
                                    cg_tc.get_coverage()), LOG_LOW);
    endfunction
  endclass

endpackage
