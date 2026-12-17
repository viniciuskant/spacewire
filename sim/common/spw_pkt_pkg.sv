package spw_pkt_pkg;
  import spw_defines_pkg::*;
  import tb_log_pkg::*;
  import spw_link_pkg::*;

  /// A packet on one link: DATA bytes ended by an EOP or EEP
  class spw_packet;
    int port;       // DUT port
    bit from_dut;   // 1: the DUT sent it, 0: the partner sent it to the DUT
    bit [7:0] data[$];
    bit eep;          // ended by an EEP instead of an EOP
    realtime t_start; // when its first character arrived
    realtime t_end;   // when the EOP/EEP arrived

    function string str();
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
  class spw_timecode;
    int port;
    bit from_dut;
    bit [7:0] value; // [7:6] control flags, [5:0] time

    function string str();
      return $sformatf("port %0d %s, time-code %02h", port, from_dut ? "from DUT" : "to DUT", value);
    endfunction
  endclass

  /// Gets packets and time-codes from the packet monitors
  virtual class spw_pkt_listener;
    pure virtual function void on_packet(spw_packet p);
    virtual function void on_timecode(spw_timecode t);
    endfunction
    // the start of a packet the link dropped before its EOP/EEP (eep = 1, t_end = the drop)
    virtual function void on_partial(spw_packet p);
    endfunction
  endclass

  /// Turns the characters of one link, both directions, into packets and
  /// time-codes. A packet in flight when the partner's link goes down is
  /// not a packet: the link does not promise to deliver it. Listeners get
  /// what there was of it through on_partial().
  class spw_pkt_monitor extends spw_char_listener;
    int port;
    link_partner partner;
    spw_pkt_listener listeners[$];

    protected bit [7:0] cur[2][$]; // packet being received, indexed by from_dut
    protected realtime t_first[2];

    function new(spw_port p);
      port = p.port;
      partner = p.partner;
      p.add_listener(this);
    endfunction

    task run();
      fork
        forever begin
          @(partner.link_down_ev);
          for (int dir = 0; dir < 2; dir++) begin
            if (cur[dir].size() > 0) begin
              spw_packet p = new_packet(dir, 1);
              tb_log::info($sformatf("port%0d.pmon", port), $sformatf("link down, dropping %0d bytes %s",
                           p.data.size(), dir ? "from the DUT" : "to the DUT"));
              foreach (listeners[i]) listeners[i].on_partial(p);
            end
          end
        end
      join_none
    endtask

    virtual function void on_char(bit from_dut, spw_char c);
      case (c.typ)
        SPW_CHAR_DATA: begin
          if (cur[from_dut].size() == 0) t_first[from_dut] = $realtime;
          cur[from_dut].push_back(c.data);
        end
        SPW_CHAR_EOP, SPW_CHAR_EEP: begin
          spw_packet p = new_packet(from_dut, c.typ == SPW_CHAR_EEP);
          tb_log::info($sformatf("port%0d.pmon", port), p.str(), LOG_HIGH);
          foreach (listeners[i]) listeners[i].on_packet(p);
        end
        SPW_CHAR_TIMECODE: begin
          spw_timecode t = new();
          t.port = port;
          t.from_dut = from_dut;
          t.value = c.data;
          tb_log::info($sformatf("port%0d.pmon", port), t.str(), LOG_HIGH);
          foreach (listeners[i]) listeners[i].on_timecode(t);
        end
        default: ; // NULL, FCT; errors are the partner's to report
      endcase
    endfunction

    /// A packet is coming in that direction
    function bit in_packet(bit from_dut);
      return cur[from_dut].size() > 0;
    endfunction

    // takes the characters received so far
    protected function spw_packet new_packet(bit from_dut, bit eep);
      spw_packet p = new();
      p.port = port;
      p.from_dut = from_dut;
      p.data = cur[from_dut];
      p.eep = eep;
      p.t_start = (cur[from_dut].size() > 0) ? t_first[from_dut] : $realtime;
      p.t_end = $realtime;
      cur[from_dut].delete();
      return p;
    endfunction
  endclass

endpackage
