package spw_pkt_pkg;
  import uvm_pkg::*;
  import spw_defines_pkg::*;
  import ds_item_pkg::*;
  import ds_partner_pkg::*;
  `include "uvm_macros.svh"

  /// A packet on one link: DATA bytes ended by an EOP or EEP
  class spw_packet_item extends uvm_sequence_item;
    `uvm_object_utils(spw_packet_item)

    int port;       // DUT port
    bit from_dut;   // 1: the DUT sent it, 0: the partner sent it to the DUT
    bit [7:0] data[$];
    bit eep;        // ended by an EEP instead of an EOP
    realtime t_end; // when the EOP/EEP arrived

    function new(string name = "spw_packet_item");
      super.new(name);
    endfunction

    virtual function string convert2string();
      string s = $sformatf("port %0d %s, %0d bytes, %s:", port, from_dut ? "from DUT" : "to DUT",
                           data.size(), eep ? "EEP" : "EOP");
      foreach (data[i]) begin
        if (i == 16) begin
          s = {s, " ..."};
          break;
        end
        s = {s, $sformatf(" %02h", data[i])};
      end
      return s;
    endfunction
  endclass

  /// A time-code on one link
  class spw_tc_item extends uvm_sequence_item;
    `uvm_object_utils(spw_tc_item)

    int port;
    bit from_dut;
    bit [7:0] value; // [7:6] control flags, [5:0] time

    function new(string name = "spw_tc_item");
      super.new(name);
    endfunction

    virtual function string convert2string();
      return $sformatf("port %0d %s, time-code %02h", port, from_dut ? "from DUT" : "to DUT", value);
    endfunction
  endclass

  `uvm_analysis_imp_decl(_to_dut)
  `uvm_analysis_imp_decl(_from_dut)

  /// Turns the characters of one link, both directions, into packets and
  /// time-codes. Connect to_dut_imp to the agent's rx_decoder and
  /// from_dut_imp to its tx_decoder. A packet in flight when the partner's
  /// link goes down is dropped: the link does not promise to deliver it.
  class spw_pkt_monitor extends uvm_component;
    `uvm_component_utils(spw_pkt_monitor)

    uvm_analysis_imp_to_dut #(ds_char_item, spw_pkt_monitor) to_dut_imp;
    uvm_analysis_imp_from_dut #(ds_char_item, spw_pkt_monitor) from_dut_imp;
    uvm_analysis_port #(spw_packet_item) pkt_ap;
    uvm_analysis_port #(spw_tc_item) tc_ap;

    int port;
    ds_partner partner; // set by the env, for link down

    protected bit [7:0] cur[2][$]; // packet being received, indexed by from_dut

    function new(string name, uvm_component parent);
      super.new(name, parent);
      to_dut_imp = new("to_dut_imp", this);
      from_dut_imp = new("from_dut_imp", this);
      pkt_ap = new("pkt_ap", this);
      tc_ap = new("tc_ap", this);
    endfunction

    function void write_to_dut(ds_char_item c);
      add_char(0, c);
    endfunction

    function void write_from_dut(ds_char_item c);
      add_char(1, c);
    endfunction

    virtual task run_phase(uvm_phase phase);
      if (partner == null) return;
      forever begin
        partner.link_down_ev.wait_trigger();
        for (int dir = 0; dir < 2; dir++) begin
          if (cur[dir].size() > 0)
            `uvm_info(get_type_name(), $sformatf("port %0d: link down, dropping %0d bytes %s", port,
                                                 cur[dir].size(), dir ? "from the DUT" : "to the DUT"), UVM_MEDIUM)
          cur[dir].delete();
        end
      end
    endtask

    protected function void add_char(bit from_dut, ds_char_item c);
      case (c.typ)
        SPW_CHAR_DATA: cur[from_dut].push_back(c.data);
        SPW_CHAR_EOP, SPW_CHAR_EEP: begin
          spw_packet_item p = spw_packet_item::type_id::create("pkt");
          p.port = port;
          p.from_dut = from_dut;
          p.data = cur[from_dut];
          p.eep = c.typ == SPW_CHAR_EEP;
          p.t_end = $realtime;
          cur[from_dut].delete();
          `uvm_info(get_type_name(), p.convert2string(), UVM_HIGH)
          pkt_ap.write(p);
        end
        SPW_CHAR_TIMECODE: begin
          spw_tc_item t = spw_tc_item::type_id::create("tc");
          t.port = port;
          t.from_dut = from_dut;
          t.value = c.data;
          `uvm_info(get_type_name(), t.convert2string(), UVM_HIGH)
          tc_ap.write(t);
        end
        default: ; // NULL, FCT; errors are the partner's to report
      endcase
    endfunction
  endclass
endpackage
