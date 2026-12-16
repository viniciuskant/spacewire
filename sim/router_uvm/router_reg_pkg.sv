package router_reg_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  /// Mirror of the register map in docs/internal/spec.adoc ("Register map"),
  /// in 32-bit word addresses. It follows the spec, not the RTL.
  ///
  /// write() applies a write the way the spec says the router does, so call
  /// it only for writes the router accepts (write_status() == 0). Live fields
  /// come from link_run[] and tc_reg, which the test keeps up to date.
  /// Sticky errors are not modelled yet: they are expected to read 0.
  class router_reg_model extends uvm_object;
    `uvm_object_utils(router_reg_model)

    localparam int unsigned MAP_END = 'h109;

    // top-level parameters (spec.adoc, "Parameters")
    bit [15:0] design_id = 16'h5357;
    bit [7:0] version_major = 1;
    bit [7:0] version_minor = 0;
    bit [15:0] manufacturer_id = 16'h0000;
    bit [7:0] rst_dest_key = 8'hAA;

    int n_ports;

    // stored state
    bit [31:0] port_rw[];  // LINK_DISABLE, LINK_START, AUTO_START, RUN_DIV of ports 1..N
    bit [31:0] table_[256];
    bit table_written[256];
    bit [31:0] router_control;
    bit [31:0] general_purpose;
    bit [31:0] clock_control;
    bit tc_en;
    bit [7:0] dest_key;

    // live state, set by the test
    bit link_run[];
    bit [5:0] tc_reg;

    function new(string name = "router_reg_model");
      super.new(name);
    endfunction

    function void init(int n);
      n_ports = n;
      port_rw = new[n + 1];
      link_run = new[n + 1];
      reset();
    endfunction

    function void reset();
      foreach (port_rw[p]) port_rw[p] = 32'h0000_0136; // start, auto start, RUN_DIV 19
      foreach (table_[a]) begin
        table_[a] = 0;
        table_written[a] = 0;
      end
      router_control = 0;
      general_purpose = 0;
      clock_control = 0;
      tc_en = 1;
      dest_key = rst_dest_key;
      tc_reg = 0;
    endfunction

    function bit in_map(int unsigned word);
      return word <= MAP_END;
    endfunction

    function bit read_only(int unsigned word);
      return word inside {'h100, 'h101, 'h103, 'h104, 'h105};
    endfunction

    function bit is_port_word(int unsigned word);
      return word >= 1 && word <= n_ports;
    endfunction

    function bit is_table(int unsigned word);
      return word >= 'h20 && word <= 'hFE;
    endfunction

    function bit is_hole(int unsigned word);
      return (word > n_ports && word < 'h20) || word == 'hFF;
    endfunction

    /// Status of a single-word write or read-modify-write to an aligned
    /// address (RTR-CFG-013, RTR-CFG-016)
    function int write_status(int unsigned word);
      return (!in_map(word) || read_only(word)) ? 10 : 0;
    endfunction

    /// Expected read value: compare (got & mask) with (exp & mask). id is
    /// the requirement the value comes from.
    function void predict(int unsigned word, output bit [31:0] exp, output bit [31:0] mask, output string id);
      mask = '1;
      exp = 0;
      if (word == 0) begin
        id = "RTR-REG-011";
      end
      else if (is_port_word(word)) begin
        id = "RTR-REG-010";
        exp = port_rw[word];
        if (link_run[word]) exp[19:16] = 4'b1101; // LINK_RUN, LINK_STATE = Run
        else mask[19:16] = 0;                    // some state on the way up
      end
      else if (is_hole(word)) begin
        id = "RTR-REG-001";
      end
      else if (is_table(word)) begin
        id = table_written[word] ? "RTR-REG-020" : "RTR-RST-004";
        exp = table_[word];
      end
      else begin
        id = "RTR-REG-030";
        case (word)
          'h100: exp = {16'h0, 8'h01, 3'b0, 5'(n_ports)};
          'h101: exp = {design_id, version_major, version_minor};
          'h102: exp = router_control;
          'h103: exp = 0; // ERROR_ACTIVE: no sticky errors modelled yet
          'h104: exp = 32'(tc_reg);
          'h105: exp = 32'(manufacturer_id);
          'h106: exp = general_purpose;
          'h107: exp = 32'(tc_en);
          'h108: exp = clock_control;
          'h109: exp = 32'(dest_key);
          default: `uvm_fatal(get_type_name(), $sformatf("word %0h is outside the map", word))
        endcase
      end
    endfunction

    function bit [31:0] value(int unsigned word);
      bit [31:0] exp, mask;
      string id;
      predict(word, exp, mask, id);
      return exp;
    endfunction

    function void write(int unsigned word, bit [31:0] d);
      if (is_port_word(word)) begin
        port_rw[word][2:0] = d[2:0];
        if (!link_run[word]) port_rw[word][10:4] = d[10:4]; // RTR-PORT-006
      end
      else if (is_table(word)) begin
        // RTR-REG-020: a valid entry for a port that does not exist is stored invalid
        table_[word] = (d[31] && d[4:0] > n_ports) ? 0 : d & 32'h8000_011F;
        table_written[word] = 1;
      end
      else begin
        case (word)
          'h102: router_control = d;
          'h106: general_purpose = d;
          'h107: tc_en = d[0];
          'h108: clock_control = d;
          'h109: dest_key = d[7:0];
          default: ; // port 0 word (ERR_CLR only), holes, read-only registers
        endcase
      end
    endfunction
  endclass
endpackage
