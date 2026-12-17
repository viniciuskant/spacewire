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
      // $display takes a format only from a literal: a ?: would print as a number
      if (n_errors == 0) $display("*** TEST PASSED ***");
      else $display("*** TEST FAILED ***");
    endfunction
  endclass

endpackage
