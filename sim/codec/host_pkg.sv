package host_pkg;
  import tb_log_pkg::*;

  // control words of the codec buffers (spw_pkg::CONST_EOP / CONST_EEP)
  parameter bit [8:0] HOST_WORD_EOP = 9'b1_0000_0000;
  parameter bit [8:0] HOST_WORD_EEP = 9'b1_0000_0001;

  typedef enum {
    HOST_END_EOP,
    HOST_END_EEP,
    HOST_END_NONE // no end marker, the next packet continues this one
  } host_end_e;

  /// A packet written to the TX buffer or read from the RX buffer
  class host_packet;
    bit [7:0] data[$];
    host_end_e end_marker = HOST_END_EOP;

    /// up to max_len random bytes, ended by an EOP or 1 in 10 times an EEP
    static function host_packet random(int unsigned max_len);
      host_packet p = new();
      repeat ($urandom_range(max_len)) p.data.push_back($urandom());
      p.end_marker = ($urandom_range(9) == 0) ? HOST_END_EEP : HOST_END_EOP;
      return p;
    endfunction

    /// buffer words of this packet, end marker included
    function void to_words(output bit [8:0] words[$]);
      words.delete();
      foreach (data[i]) words.push_back({1'b0, data[i]});
      case (end_marker)
        HOST_END_EOP: words.push_back(HOST_WORD_EOP);
        HOST_END_EEP: words.push_back(HOST_WORD_EEP);
        default: ;
      endcase
    endfunction

    function bit equals(host_packet other);
      return data == other.data && end_marker == other.end_marker;
    endfunction

    function string str();
      string s = $sformatf("len=%0d end=%s", data.size(), end_marker.name());
      for (int i = 0; i < data.size() && i < 8; i++) s = {s, $sformatf(" %02h", data[i])};
      if (data.size() > 8) s = {s, " ..."};
      return s;
    endfunction
  endclass

  /// Gets what crosses the host side of the codec
  virtual class host_listener;
    virtual function void on_tx_packet(host_packet p); endfunction  // written by the host
    virtual function void on_rx_packet(host_packet p); endfunction  // read by the host
    virtual function void on_tx_timecode(bit [7:0] v); endfunction
    virtual function void on_rx_timecode(bit [7:0] v); endfunction
  endclass

  /// Drives the host side of the codec.
  ///
  /// Packets are written to the TX buffer word by word, holding each word
  /// until o_tx_full is low. In parallel, the RX buffer is drained on its
  /// own, reading on rx_read_pct percent of the cycles. One operation at a
  /// time: a time-code waits for the packet being written, and the other way
  /// round.
  class host_driver;
    virtual spw_host_if vif;

    int unsigned rx_read_pct = 100; // chance of reading the RX buffer on a cycle
    int unsigned tx_gap_max = 0;    // max idle cycles between two TX words
    // link control inputs at reset
    bit [6:0] run_div = 19;         // 10 Mbit/s with the 200 MHz reference
    bit link_start = 1;
    bit auto_start = 0;
    bit link_disable = 0;

    protected semaphore lock = new(1);

    function new(virtual spw_host_if vif);
      this.vif = vif;
    endfunction

    /// Drives the reset values of the inputs, then drains the RX buffer
    task run();
      if (rx_read_pct > 100) tb_log::fatal("HOST", $sformatf("rx_read_pct must be <= 100, got %0d", rx_read_pct));
      vif.drv_cb.i_run_div <= run_div;
      vif.drv_cb.i_link_start <= link_start;
      vif.drv_cb.i_auto_start <= auto_start;
      vif.drv_cb.i_link_disable <= link_disable;
      vif.drv_cb.i_tx_wdata <= '0;
      vif.drv_cb.i_tx_wr <= 0;
      vif.drv_cb.i_rx_rd <= 0;
      vif.drv_cb.i_timecode <= '0;
      vif.drv_cb.i_tick <= 0;
      fork
        begin
          wait (vif.rst_n === 1);
          drain_rx();
        end
      join_none
    endtask

    task send_packet(host_packet p);
      bit [8:0] words[$];
      lock.get();
      wait (vif.rst_n === 1);
      @(vif.drv_cb); // every operation starts right after a clock edge
      p.to_words(words);
      foreach (words[i]) begin
        int unsigned gap = (i == 0) ? 0 : $urandom_range(tx_gap_max);
        if (gap > 0) begin
          vif.drv_cb.i_tx_wr <= 0;
          repeat (gap) @(vif.drv_cb);
        end
        send_word(words[i]);
      end
      vif.drv_cb.i_tx_wr <= 0;
      lock.put();
    endtask

    // One-cycle tick. The DUT drops it if it is not in Run or still holds the
    // previous time-code: callers have to space them
    task send_timecode(bit [7:0] v);
      lock.get();
      wait (vif.rst_n === 1);
      @(vif.drv_cb);
      vif.drv_cb.i_timecode <= v;
      vif.drv_cb.i_tick <= 1;
      @(vif.drv_cb);
      vif.drv_cb.i_tick <= 0;
      lock.put();
    endtask

    task set_run_div(bit [6:0] d);
      @(vif.drv_cb);
      run_div = d;
      vif.drv_cb.i_run_div <= d;
    endtask

    task set_link(bit start, bit auto_start, bit disable_link);
      @(vif.drv_cb);
      link_start = start;
      this.auto_start = auto_start;
      link_disable = disable_link;
      vif.drv_cb.i_link_start <= start;
      vif.drv_cb.i_auto_start <= auto_start;
      vif.drv_cb.i_link_disable <= disable_link;
    endtask

    // Must be called right after a clock edge. Returns right after the edge
    // where the DUT took the word, so words can go back to back.
    protected task send_word(bit [8:0] w);
      vif.drv_cb.i_tx_wdata <= w;
      vif.drv_cb.i_tx_wr <= 1;
      do @(vif.drv_cb); while (vif.drv_cb.o_tx_full !== 0);
    endtask

    protected task drain_rx();
      forever begin
        @(vif.drv_cb);
        vif.drv_cb.i_rx_rd <= ($urandom_range(99) < rx_read_pct);
      end
    endtask
  endclass

  /// Rebuilds packets from the words that cross the host buffers:
  ///   TX: written while i_tx_wr && !o_tx_full
  ///   RX: read while i_rx_rd && o_rx_valid
  /// A packet is published when its EOP/EEP goes through. Partial packets
  /// are dropped on reset.
  ///
  /// It also follows the status outputs: link_state is the DUT's state
  /// (spw_pkg::e_link_state), and link_errors counts o_link_error pulses.
  class host_monitor;
    virtual spw_host_if vif;
    host_listener listeners[$];

    bit [2:0] link_state;
    int unsigned link_errors;

    protected bit [7:0] tx_data[$];
    protected bit [7:0] rx_data[$];

    function new(virtual spw_host_if vif);
      this.vif = vif;
    endfunction

    task run();
      fork
        watch();
      join_none
    endtask

    /// End of test: data words left without their EOP/EEP
    function void final_checks();
      if (tx_data.size() > 0 || rx_data.size() > 0)
        tb_log::info("HOST", $sformatf("test ended inside a packet: %0d TX / %0d RX data words without EOP/EEP",
                                       tx_data.size(), rx_data.size()), LOG_LOW);
    endfunction

    protected task watch();
      forever begin
        @(vif.mon_cb);

        if (vif.rst_n !== 1) begin
          tx_data.delete();
          rx_data.delete();
          continue;
        end

        if (vif.mon_cb.i_tx_wr === 1 && vif.mon_cb.o_tx_full === 0)
          collect_word(0, vif.mon_cb.i_tx_wdata);

        if (vif.mon_cb.i_rx_rd === 1 && vif.mon_cb.o_rx_valid === 1)
          collect_word(1, vif.mon_cb.o_rx_rdata);

        if (vif.mon_cb.i_tick === 1)
          foreach (listeners[i]) listeners[i].on_tx_timecode(vif.mon_cb.i_timecode);

        if (vif.mon_cb.o_tick === 1)
          foreach (listeners[i]) listeners[i].on_rx_timecode(vif.mon_cb.o_timecode);

        if (!$isunknown(vif.mon_cb.o_link_state) && vif.mon_cb.o_link_state != link_state) begin
          tb_log::info("HOST", $sformatf("DUT link state %0d -> %0d", link_state, vif.mon_cb.o_link_state), LOG_HIGH);
          link_state = vif.mon_cb.o_link_state;
        end

        if (vif.mon_cb.o_link_error === 1) begin
          link_errors++;
          tb_log::info("HOST", "DUT reported a link error", LOG_LOW);
        end
      end
    endtask

    protected function void collect_word(bit rx, bit [8:0] w);
      host_packet p;

      if (!w[8]) begin
        if (rx) rx_data.push_back(w[7:0]);
        else tx_data.push_back(w[7:0]);
        return;
      end

      p = new();
      case (w)
        HOST_WORD_EOP: p.end_marker = HOST_END_EOP;
        HOST_WORD_EEP: p.end_marker = HOST_END_EEP;
        default: begin
          tb_log::error("HOST", $sformatf("invalid control word 0x%03h on the %s buffer", w, rx ? "RX" : "TX"));
          return;
        end
      endcase

      if (rx) begin
        p.data = rx_data;
        rx_data.delete();
        foreach (listeners[i]) listeners[i].on_rx_packet(p);
      end
      else begin
        p.data = tx_data;
        tx_data.delete();
        foreach (listeners[i]) listeners[i].on_tx_packet(p);
      end
    endfunction
  endclass

endpackage
