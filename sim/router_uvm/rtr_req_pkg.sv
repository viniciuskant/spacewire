package rtr_req_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  /// Requirement checks. Every router check names the RTR-* ID of
  /// docs/internal/spec.adoc it verifies, so a run ends with a table of
  /// pass/fail counts per requirement.
  ///
  /// A failing check of a requirement the RTL does not meet yet (marked
  /// *[RTL pending]* in the spec) is reported as XFAIL instead of an error,
  /// and a passing one as XPASS, a reminder to take it off the pending list.
  class rtr_reqs;
    static int unsigned n_pass[string];
    static int unsigned n_fail[string];
    static int unsigned n_xfail[string];
    static bit pending[string];

    // spec.adoc, "Implementation status"
    static function void init_pending();
      string ids[] = '{
        "RTR-GEN-002",
        "RTR-PORT-011", "RTR-PORT-012", "RTR-PORT-013",
        "RTR-RTE-003", "RTR-RTE-004", "RTR-RTE-011",
        "RTR-TC-007",
        "RTR-CFG-012", "RTR-CFG-013", "RTR-CFG-016", "RTR-CFG-018",
        "RTR-REG-010", "RTR-REG-011", "RTR-REG-020", "RTR-REG-021", "RTR-REG-030"
      };
      foreach (ids[i]) pending[ids[i]] = 1;
    endfunction

    static function bit chk(string id, bit ok, string msg);
      if (!n_pass.exists(id)) begin
        n_pass[id] = 0;
        n_fail[id] = 0;
        n_xfail[id] = 0;
      end
      if (ok) begin
        n_pass[id]++;
        `uvm_info(id, {"PASS: ", msg}, UVM_MEDIUM)
      end
      else if (pending.exists(id)) begin
        n_xfail[id]++;
        `uvm_info(id, {"XFAIL (RTL pending): ", msg}, UVM_LOW)
      end
      else begin
        n_fail[id]++;
        `uvm_error(id, msg)
      end
      return ok;
    endfunction

    static function void report();
      string s = "\nRequirement      pass  fail xfail\n";
      foreach (n_pass[id]) begin
        s = {s, $sformatf("%-15s %5d %5d %5d", id, n_pass[id], n_fail[id], n_xfail[id])};
        if (pending.exists(id) && n_xfail[id] == 0 && n_pass[id] > 0) s = {s, "  XPASS: still on the pending list"};
        s = {s, "\n"};
      end
      `uvm_info("RTR", s, UVM_NONE)
    endfunction
  endclass
endpackage
