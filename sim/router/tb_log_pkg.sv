package tb_log_pkg;

  typedef enum int { LOG_LOW = 0, LOG_MEDIUM = 1, LOG_HIGH = 2 } log_level_e;

  /// Messages and error counting for the testbench. A test passes when it
  /// ends with no errors. Verbosity comes from +VERBOSITY=LOW|MEDIUM|HIGH
  /// (default LOW): info() messages above it are not printed.
  class tb_log;
    static log_level_e verbosity = LOG_LOW;
    static int unsigned n_errors;
    static int unsigned n_warnings;

    static function void init();
      string v;
      if ($value$plusargs("VERBOSITY=%s", v)) begin
        case (v)
          "LOW": verbosity = LOG_LOW;
          "MEDIUM": verbosity = LOG_MEDIUM;
          "HIGH": verbosity = LOG_HIGH;
          default: warning("LOG", $sformatf("unknown +VERBOSITY=%s, using LOW", v));
        endcase
      end
    endfunction

    static function void info(string id, string msg, log_level_e level = LOG_MEDIUM);
      if (level <= verbosity) $display("%0t ns INFO    [%s] %s", $realtime / 1ns, id, msg);
    endfunction

    static function void warning(string id, string msg);
      n_warnings++;
      $display("%0t ns WARNING [%s] %s", $realtime / 1ns, id, msg);
    endfunction

    static function void error(string id, string msg);
      n_errors++;
      $display("%0t ns ERROR   [%s] %s", $realtime / 1ns, id, msg);
    endfunction

    /// A bug in the testbench itself, or nothing sensible left to do: ends the run
    static function void fatal(string id, string msg);
      n_errors++;
      $display("%0t ns FATAL   [%s] %s", $realtime / 1ns, id, msg);
      summary();
      $finish(1);
    endfunction

    static function void summary();
      $display("--------------------------------------------");
      $display("Warnings: %0d  Errors: %0d", n_warnings, n_errors);
      $display(n_errors == 0 ? "*** TEST PASSED ***" : "*** TEST FAILED ***");
    endfunction
  endclass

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
        tb_log::info(id, {"PASS: ", msg}, LOG_MEDIUM);
      end
      else if (pending.exists(id)) begin
        n_xfail[id]++;
        tb_log::info(id, {"XFAIL (RTL pending): ", msg}, LOG_LOW);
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
