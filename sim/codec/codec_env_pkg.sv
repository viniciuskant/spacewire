package codec_env_pkg;
  import spw_defines_pkg::*;
  import tb_log_pkg::*;
  import spw_link_pkg::*;
  import host_pkg::*;

  /// End to end checks of the codec, in order:
  ///   host TX buffer -> DUT on the wire (packets and time-codes)
  ///   partner on the wire -> host RX buffer (packets and time-codes)
  ///
  /// Wire characters are grouped into packets the same way the host buffers
  /// carry them: DATA bytes ended by an EOP or EEP. Whatever is in flight
  /// when the link goes down is dropped, since the codec does not promise
  /// to deliver it. Wire characters only count while the partner is in Run:
  /// outside it they are link start-up (or a character cut by a link reset),
  /// and an N-Char there is already an error from the partner.
  class codec_scoreboard extends spw_char_listener;
    link_partner partner;

    int unsigned wire_pkts_checked, host_pkts_checked;
    int unsigned wire_tcs_checked, host_tcs_checked;
    int unsigned dropped;

    protected host_packet exp_wire_pkts[$];
    protected host_packet exp_host_pkts[$];
    protected bit [7:0] exp_wire_tcs[$];
    protected bit [7:0] exp_host_tcs[$];
    protected bit [7:0] dut_pkt_data[$];
    protected bit [7:0] partner_pkt_data[$];

    function new(link_partner partner);
      this.partner = partner;
    endfunction

    task run();
      fork
        flush_on_link_down();
      join_none
    endtask

    /// True when nothing sent is still on its way
    function bit drained();
      return exp_wire_pkts.size() == 0 && exp_host_pkts.size() == 0 &&
             exp_wire_tcs.size() == 0 && exp_host_tcs.size() == 0 &&
             dut_pkt_data.size() == 0 && partner_pkt_data.size() == 0;
    endfunction

    task wait_drained(realtime tmo);
      realtime t_end = $realtime + tmo;
      while (!drained() && $realtime < t_end) #1us;
    endtask

    // ---------------------------------------------------------- host side

    function void host_wrote_packet(host_packet p);
      exp_wire_pkts.push_back(p);
    endfunction

    function void host_wrote_timecode(bit [7:0] v);
      exp_wire_tcs.push_back(v);
    endfunction

    function void host_read_packet(host_packet p);
      if (exp_host_pkts.size() == 0)
        tb_log::error("SB", $sformatf("host read a packet the partner never sent: %s", p.str()));
      else
        compare_pkt("wire -> host", exp_host_pkts.pop_front(), p);
      host_pkts_checked++;
    endfunction

    function void host_got_timecode(bit [7:0] v);
      if (exp_host_tcs.size() == 0)
        tb_log::error("SB", $sformatf("host got a time-code the partner never sent: %0d", v));
      else
        compare_tc("wire -> host", exp_host_tcs.pop_front(), v);
      host_tcs_checked++;
    endfunction

    // ---------------------------------------------------------- wire side

    virtual function void on_char(bit from_dut, spw_char c);
      if (!partner.link_is_up()) return;
      if (from_dut) dut_char(c);
      else partner_char(c);
    endfunction

    protected function void dut_char(spw_char c);
      host_packet p;
      case (c.typ)
        SPW_CHAR_DATA: dut_pkt_data.push_back(c.data);
        SPW_CHAR_EOP, SPW_CHAR_EEP: begin
          p = new_packet(dut_pkt_data, c.typ);
          if (exp_wire_pkts.size() == 0)
            tb_log::error("SB", $sformatf("DUT sent a packet the host never wrote: %s", p.str()));
          else
            compare_pkt("host -> wire", exp_wire_pkts.pop_front(), p);
          wire_pkts_checked++;
        end
        SPW_CHAR_TIMECODE: begin
          if (exp_wire_tcs.size() == 0)
            tb_log::error("SB", $sformatf("DUT sent a time-code the host never wrote: %0d", c.data));
          else
            compare_tc("host -> wire", exp_wire_tcs.pop_front(), c.data);
          wire_tcs_checked++;
        end
        default: ; // NULLs, FCTs and errors belong to the link, not to the data
      endcase
    endfunction

    protected function void partner_char(spw_char c);
      case (c.typ)
        SPW_CHAR_DATA: partner_pkt_data.push_back(c.data);
        SPW_CHAR_EOP, SPW_CHAR_EEP: exp_host_pkts.push_back(new_packet(partner_pkt_data, c.typ));
        SPW_CHAR_TIMECODE: exp_host_tcs.push_back(c.data);
        default: ;
      endcase
    endfunction

    // ------------------------------------------------------------ helpers

    protected task flush_on_link_down();
      forever begin
        @(partner.link_down_ev);
        dropped += exp_wire_pkts.size() + exp_host_pkts.size() + exp_wire_tcs.size() + exp_host_tcs.size();
        tb_log::info("SB", $sformatf("link down, dropping %0d/%0d packets and %0d/%0d time-codes in flight (to wire/to host)",
                                     exp_wire_pkts.size(), exp_host_pkts.size(),
                                     exp_wire_tcs.size(), exp_host_tcs.size()), LOG_LOW);
        exp_wire_pkts.delete();
        exp_host_pkts.delete();
        exp_wire_tcs.delete();
        exp_host_tcs.delete();
        dut_pkt_data.delete();
        partner_pkt_data.delete();
      end
    endtask

    protected function host_packet new_packet(ref bit [7:0] data[$], input ds_char_kind_e end_typ);
      host_packet p = new();
      p.data = data;
      p.end_marker = (end_typ == SPW_CHAR_EEP) ? HOST_END_EEP : HOST_END_EOP;
      data.delete();
      return p;
    endfunction

    protected function void compare_pkt(string path, host_packet exp, host_packet act);
      if (!exp.equals(act))
        tb_log::error("SB", $sformatf("%s packet mismatch: expected %s, got %s", path, exp.str(), act.str()));
    endfunction

    protected function void compare_tc(string path, bit [7:0] exp, bit [7:0] act);
      if (exp != act)
        tb_log::error("SB", $sformatf("%s time-code mismatch: expected %0d, got %0d", path, exp, act));
    endfunction

    function void final_checks();
      tb_log::info("SB", $sformatf("checked %0d/%0d packets and %0d/%0d time-codes (host -> wire / wire -> host), %0d dropped on link down",
                                   wire_pkts_checked, host_pkts_checked, wire_tcs_checked, host_tcs_checked, dropped), LOG_LOW);
      if (!drained())
        tb_log::error("SB", $sformatf({"test ended with %0d/%0d packets and %0d/%0d time-codes never delivered ",
                                       "and %0d/%0d bytes of unfinished packets on the wire (to wire/to host)"},
                                      exp_wire_pkts.size(), exp_host_pkts.size(), exp_wire_tcs.size(), exp_host_tcs.size(),
                                      dut_pkt_data.size(), partner_pkt_data.size()));
    endfunction
  endclass

  /// Passes what the host monitor sees to the scoreboard
  class codec_sb_host_listener extends host_listener;
    codec_scoreboard sb;

    function new(codec_scoreboard sb);
      this.sb = sb;
    endfunction

    virtual function void on_tx_packet(host_packet p); sb.host_wrote_packet(p); endfunction
    virtual function void on_rx_packet(host_packet p); sb.host_read_packet(p); endfunction
    virtual function void on_tx_timecode(bit [7:0] v); sb.host_wrote_timecode(v); endfunction
    virtual function void on_rx_timecode(bit [7:0] v); sb.host_got_timecode(v); endfunction
  endclass

  /// ds: the link partner on D/S. host, hmon: the user of the buffer,
  /// time-code and link control ports. sb: checks one against the other.
  class codec_env;
    spw_port ds;
    host_driver host;
    host_monitor hmon;
    codec_scoreboard sb;

    function new(virtual spw_serial_if sif, virtual spw_host_if hif);
      codec_sb_host_listener sb_host;
      ds = new(1, sif);
      host = new(hif);
      hmon = new(hif);
      sb = new(ds.partner);
      ds.add_listener(sb);
      sb_host = new(sb);
      hmon.listeners.push_back(sb_host);
    endfunction

    task start();
      ds.run();
      host.run();
      hmon.run();
      sb.run();
    endtask

    function void final_checks();
      hmon.final_checks();
      sb.final_checks();
    endfunction
  endclass

endpackage
