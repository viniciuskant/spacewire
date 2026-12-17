package rtr_req_pkg;
  import tb_log_pkg::*;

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
      string none[$];
      return chk_dep(id, none, ok, msg);
    endfunction

    /// A check of id that can only pass once the requirements in deps are
    /// met, e.g. logical routing needs the routing table entry format. A
    /// failure while one of deps is pending is an XFAIL of id.
    static function bit chk_dep(string id, string deps[$], bit ok, string msg);
      string blocker = pending.exists(id) ? id : "";
      foreach (deps[i])
        if (blocker == "" && pending.exists(deps[i])) blocker = deps[i];
      if (!n_pass.exists(id)) begin
        n_pass[id] = 0;
        n_fail[id] = 0;
        n_xfail[id] = 0;
      end
      if (ok) begin
        n_pass[id]++;
        tb_log::info(id, {"PASS: ", msg}, LOG_MEDIUM);
      end
      else if (blocker != "") begin
        n_xfail[id]++;
        tb_log::info(id, {"XFAIL (RTL pending", (blocker == id) ? "" : {": ", blocker}, "): ", msg}, LOG_LOW);
      end
      else begin
        n_fail[id]++;
        tb_log::error(id, msg);
      end
      return ok;
    endfunction

    static function void report();
      $display("");
      $display("Requirement      pass  fail xfail");
      foreach (n_pass[id])
        $display("%-15s %5d %5d %5d%s", id, n_pass[id], n_fail[id], n_xfail[id],
                 (pending.exists(id) && n_xfail[id] == 0 && n_pass[id] > 0) ? "  XPASS: still on the pending list" : "");
    endfunction
  endclass

endpackage
