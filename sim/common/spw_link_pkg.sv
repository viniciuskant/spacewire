package spw_link_pkg;
  import spw_defines_pkg::*;
  import codec_utils_pkg::*;
  import tb_log_pkg::*;

  /// One SpaceWire character: DATA, EOP, EEP, FCT, NULL, TIMECODE, or
  /// ERROR (only from the receiver)
  class spw_char;
    ds_char_kind_e typ;
    bit [7:0] data;          // DATA and TIMECODE
    ds_err_e err;            // set by the receiver
    bit got_parity_err;      // set by the receiver
    bit inject_parity_err;   // for the transmitter
    bit inject_esc_err;      // for the transmitter: NULL or TIMECODE as ESC ESC
    bit then_mute;           // for the transmitter: mute right after this character
    bit sent;                // set by the transmitter once the last bit is out

    function new(ds_char_kind_e typ = SPW_CHAR_NULL, bit [7:0] data = 0);
      this.typ = typ;
      this.data = data;
    endfunction

    function bit is_nchar();
      return typ inside {SPW_CHAR_DATA, SPW_CHAR_EOP, SPW_CHAR_EEP};
    endfunction

    function string str();
      string s = typ.name();
      if (typ inside {SPW_CHAR_DATA, SPW_CHAR_TIMECODE}) s = {s, $sformatf(" %02h", data)};
      if (err != SPW_ERR_NONE) s = {s, " ", err.name()};
      return s;
    endfunction
  endclass

  /// Gets the characters of one link. from_dut tells the direction.
  virtual class spw_char_listener;
    pure virtual function void on_char(bit from_dut, spw_char c);
    // the direction went silent: its transmitter was reset
    virtual function void on_idle(bit from_dut);
    endfunction
  endclass

  /// DS receiver for one direction of a link. Event-driven: no sampling
  /// clock, it wakes on every change of D or S. Exactly one of them changes
  /// per bit, so a change of D ^ S is a bit, and the bit is D.
  ///
  /// Bits become characters, ESC + FCT becomes NULL and ESC + DATA a
  /// time-code; ESC followed by EOP, EEP or ESC is an ERROR character.
  /// A direction with no transition for silence_timeout is idle: the
  /// character in progress is dropped and parity restarts.
  class ds_rx;
    int port;
    bit from_dut; // 1: DUT outputs (dout/sout), 0: DUT inputs (din/sin)
    virtual spw_serial_if vif;
    spw_char_listener listeners[$];

    realtime silence_timeout = 850ns;
    // two bits closer than this are a glitch: half a bit at 200 Mb/s
    realtime min_bit_period = 2.5ns;
    // D and S are read this long after they change, so that changes in the
    // same time step settle first
    realtime settle_time = 1ps;

    // bit period statistics since clear_bit_stats(); only bits that follow
    // another bit count, so the gap after an idle line is not a bit period
    realtime bit_min, bit_max;
    int unsigned bit_cnt;

    protected bit active;
    protected realtime last_edge;
    protected event active_ev;
    protected int unsigned nbits;
    protected bit parity_bit, char_flag;
    protected bit [7:0] payload;     // data LSB first, or the 2 control bits
    protected bit prev_payload_xor;
    protected bit esc_pending;       // last character was an ESC
    protected bit esc_parity_err;

    function new(int port, bit from_dut, virtual spw_serial_if vif);
      this.port = port;
      this.from_dut = from_dut;
      this.vif = vif;
    endfunction

    function void clear_bit_stats();
      bit_cnt = 0;
      bit_min = 0;
      bit_max = 0;
    endfunction

    task run();
      fork
        watch_edges();
        watch_silence();
      join
    endtask

    protected function string name();
      return $sformatf("port%0d.rx_%s", port, from_dut ? "from_dut" : "to_dut");
    endfunction

    protected task watch_edges();
      logic d, s;
      bit x, x_last = 0;
      realtime t;
      forever begin
        if (from_dut) @(vif.dout or vif.sout);
        else @(vif.din or vif.sin);
        t = $realtime;
        #(settle_time);

        d = from_dut ? vif.dout : vif.din;
        s = from_dut ? vif.sout : vif.sin;
        if ($isunknown({d, s})) continue; // before reset
        x = d ^ s;
        // nothing changed in the end, or D and S changed together (a
        // transmitter reset): not a bit
        if (x == x_last) continue;
        x_last = x;

        if (active) begin
          if (min_bit_period > 0 && t - last_edge < min_bit_period)
            tb_log::warning(name(), $sformatf("glitch, two bits %0t apart", t - last_edge));
          add_bit_period(t - last_edge);
        end
        last_edge = t;
        if (!active) begin
          active = 1;
          ->active_ev;
        end
        push_bit(d);
      end
    endtask

    // Sleeps while bits arrive, and marks the direction idle silence_timeout
    // after its last edge
    protected task watch_silence();
      forever begin
        if (!active) @(active_ev);
        while ($realtime < last_edge + silence_timeout)
          #(last_edge + silence_timeout - $realtime);
        go_idle();
      end
    endtask

    protected function void add_bit_period(realtime p);
      if (bit_cnt == 0 || p < bit_min) bit_min = p;
      if (bit_cnt == 0 || p > bit_max) bit_max = p;
      bit_cnt++;
    endfunction

    protected function void go_idle();
      if (nbits > 0)
        tb_log::info(name(), $sformatf("went idle %0d bits into a character, dropping it", nbits));
      active = 0;
      nbits = 0;
      prev_payload_xor = 0;
      esc_pending = 0;
      foreach (listeners[i]) listeners[i].on_idle(from_dut);
    endfunction

    // A character's parity bit covers the previous character's payload plus
    // its own parity and control flag
    protected function void push_bit(bit d);
      if (nbits == 0)
        parity_bit = d;
      else if (nbits == 1)
        char_flag = d;
      else if (char_flag)
        payload[3 - nbits] = d; // control code, bit 1 first
      else
        payload[nbits - 2] = d; // data, LSB first
      nbits++;

      if (nbits == (char_flag ? 4 : 10)) begin
        // odd parity: a correct character always xors to 1
        bit parity_err = ~(prev_payload_xor ^ parity_bit ^ char_flag);
        ds_raw_kind_e k = SPW_RAW_DATA;
        if (char_flag) begin
          case (payload[1:0])
            SPW_CHAR_FCT_CODE: k = SPW_RAW_FCT;
            SPW_CHAR_EOP_CODE: k = SPW_RAW_EOP;
            SPW_CHAR_EEP_CODE: k = SPW_RAW_EEP;
            SPW_CHAR_ESC_CODE: k = SPW_RAW_ESC;
          endcase
          prev_payload_xor = ^payload[1:0];
        end
        else begin
          prev_payload_xor = ^payload;
        end
        nbits = 0;
        decode(k, payload, parity_err);
      end
    endfunction

    // raw characters -> characters (ESC + FCT = NULL, ESC + DATA = time-code)
    protected function void decode(ds_raw_kind_e k, bit [7:0] d, bit parity_err);
      spw_char c = new();
      bit was_esc = esc_pending;
      c.got_parity_err = parity_err | (was_esc && esc_parity_err);
      esc_pending = 0;

      case (k)
        SPW_RAW_DATA: begin
          c.typ = was_esc ? SPW_CHAR_TIMECODE : SPW_CHAR_DATA;
          c.data = d;
        end
        SPW_RAW_FCT: c.typ = was_esc ? SPW_CHAR_NULL : SPW_CHAR_FCT;
        SPW_RAW_EOP: c.typ = SPW_CHAR_EOP;
        SPW_RAW_EEP: c.typ = SPW_CHAR_EEP;
        SPW_RAW_ESC: if (!was_esc) begin
          // the next character decides what this is
          esc_pending = 1;
          esc_parity_err = parity_err;
          return;
        end
      endcase

      if (was_esc && k inside {SPW_RAW_EOP, SPW_RAW_EEP, SPW_RAW_ESC}) begin
        c.typ = SPW_CHAR_ERROR;
        c.err = SPW_ERR_ESC;
      end
      else if (c.got_parity_err) begin
        c.err = SPW_ERR_PARITY;
      end

      tb_log::info(name(), c.str(), LOG_HIGH);
      foreach (listeners[i]) listeners[i].on_char(from_dut, c);
    endfunction
  endclass

  /// Link partner: the far end of a DUT port (ECSS-E-ST-50-12C 8.5). Runs
  /// the link state machine from the characters the DUT sends and tells the
  /// transmitter what it may send:
  ///   tx_enabled():      Started/Connecting/Run, idle time is filled with NULLs
  ///   fct_wanted():      Connecting/Run, while the DUT can take more credit
  ///   take_tx_credit():  one N-Char, only in Run and with credit from the DUT
  ///
  /// Anything the DUT does that sends the link to ErrorReset (parity/escape
  /// errors, characters not allowed in the current state, credit errors,
  /// disconnects, start-up timeouts) is an error while report_errors is set.
  ///
  /// A passive partner stays silent in ErrorReset and ignores the DUT, to
  /// watch what the DUT does on its own. Set it before run().
  class link_partner extends spw_char_listener;
    int port;
    bit passive = 0;
    bit link_start = 1;    // leave Ready on its own
    bit auto_fct = 1;      // grant credit to the DUT whenever there is room
    bit report_errors = 1; // link errors are DUT bugs

    link_state_e state = SPW_ST_ERROR_RESET;
    int tx_credit; // N-Chars the DUT still accepts from us
    int rx_credit; // N-Chars we still accept from the DUT
    int unsigned link_ups;
    realtime t_link_up;
    event link_up_ev;
    event link_down_ev;

    protected bit got_null;
    protected bit got_fct;
    protected bit error;
    protected event state_ev; // something the state machine waits on changed

    typedef enum { WAIT_NONE, WAIT_NULL, WAIT_FCT, WAIT_START } wait_e;

    function new(int port);
      this.port = port;
    endfunction

    // ---------------------------------------------------- transmitter side

    function bit tx_enabled();
      return state inside {SPW_ST_STARTED, SPW_ST_CONNECTING, SPW_ST_RUN};
    endfunction

    function bit fct_wanted();
      return auto_fct && state inside {SPW_ST_CONNECTING, SPW_ST_RUN} &&
             rx_credit + SPW_FCT_CREDIT_STEP <= SPW_FCT_CREDIT_MAX;
    endfunction

    function void fct_sent();
      rx_credit += SPW_FCT_CREDIT_STEP;
    endfunction

    function bit take_tx_credit();
      if (state != SPW_ST_RUN || tx_credit == 0) return 0;
      tx_credit--;
      return 1;
    endfunction

    // --------------------------------------------------------- test side

    function void start();
      link_start = 1;
      ->state_ev;
    endfunction

    function bit link_is_up();
      return state == SPW_ST_RUN;
    endfunction

    // ------------------------------------------------------ receiver side

    virtual function void on_char(bit from_dut, spw_char c);
      if (passive || !from_dut) return;
      if (state == SPW_ST_ERROR_RESET) return; // receiver held in reset

      if (c.err != SPW_ERR_NONE) begin
        link_error($sformatf("DUT sent %s", c.str()));
        return;
      end

      case (c.typ)
        SPW_CHAR_NULL: got_null = 1;
        SPW_CHAR_FCT: begin
          if (state inside {SPW_ST_ERROR_WAIT, SPW_ST_READY, SPW_ST_STARTED}) begin
            link_error($sformatf("DUT sent an FCT in %s", state.name()));
          end
          else begin
            tx_credit += SPW_FCT_CREDIT_STEP;
            got_fct = 1;
            if (tx_credit > SPW_FCT_CREDIT_MAX)
              link_error($sformatf("credit error: DUT granted %0d characters, more than %0d",
                                   tx_credit, SPW_FCT_CREDIT_MAX));
          end
        end
        SPW_CHAR_DATA, SPW_CHAR_EOP, SPW_CHAR_EEP: begin
          if (state != SPW_ST_RUN)
            link_error($sformatf("DUT sent %s in %s", c.str(), state.name()));
          else if (rx_credit == 0)
            link_error($sformatf("credit error: DUT sent %s without credit", c.str()));
          else
            rx_credit--;
        end
        SPW_CHAR_TIMECODE: begin
          if (state != SPW_ST_RUN)
            link_error($sformatf("DUT sent %s in %s", c.str(), state.name()));
        end
        default: ;
      endcase
      ->state_ev;
    endfunction

    // the DUT's transmitter went silent: a disconnect unless we are in reset
    virtual function void on_idle(bit from_dut);
      if (!passive && from_dut && state != SPW_ST_ERROR_RESET)
        link_error($sformatf("disconnect: DUT stopped sending in %s", state.name()));
    endfunction

    protected function string name();
      return $sformatf("port%0d.partner", port);
    endfunction

    protected function void link_error(string msg);
      if (error) return; // already on the way to ErrorReset
      if (report_errors) tb_log::error(name(), msg);
      else tb_log::info(name(), msg);
      error = 1;
      ->state_ev;
    endfunction

    // ----------------------------------------------------- state machine

    task run();
      bit ok;
      if (passive) return;
      forever begin
        if (state == SPW_ST_RUN) ->link_down_ev;

        set_state(SPW_ST_ERROR_RESET);
        tx_credit = 0;
        rx_credit = 0;
        got_null = 0;
        got_fct = 0;
        #(SPW_T_ERR_RST_DWELL);
        error = 0;

        set_state(SPW_ST_ERROR_WAIT);
        wait_for(WAIT_NONE, SPW_T_ERR_WAIT_DWELL, ok);
        if (error) continue;

        set_state(SPW_ST_READY);
        wait_for(WAIT_START, 0, ok);
        if (!ok) continue;

        set_state(SPW_ST_STARTED);
        wait_for(WAIT_NULL, SPW_T_STARTED_TIMEOUT, ok);
        if (!ok) begin
          link_error("timeout in Started: no NULL from the DUT");
          continue;
        end

        set_state(SPW_ST_CONNECTING);
        wait_for(WAIT_FCT, SPW_T_CONNECTING_TIMEOUT, ok);
        if (!ok) begin
          link_error("timeout in Connecting: no FCT from the DUT");
          continue;
        end

        set_state(SPW_ST_RUN);
        link_ups++;
        t_link_up = $realtime;
        tb_log::info(name(), "link up", LOG_LOW);
        ->link_up_ev;
        wait_for(WAIT_NONE, 0, ok); // until an error
        tb_log::info(name(), "link down", LOG_LOW);
      end
    endtask

    protected function void set_state(link_state_e s);
      tb_log::info(name(), $sformatf("%s -> %s", state.name(), s.name()), LOG_HIGH);
      state = s;
    endfunction

    protected function bit cond_met(wait_e what);
      case (what)
        WAIT_NULL: return got_null;
        WAIT_FCT: return got_fct;
        WAIT_START: return link_start;
        default: return 0;
      endcase
    endfunction

    // Waits for what, an error or tmo (0 waits forever). ok = 1 if what happened
    protected task wait_for(wait_e what, realtime tmo, output bit ok);
      fork
        begin
          fork
            while (!error && !cond_met(what)) @(state_ev);
            if (tmo > 0) #(tmo);
            else forever #1ms;
          join_any
          disable fork;
        end
      join
      ok = !error && cond_met(what);
    endtask
  endclass

  /// DS transmitter of the link partner. Each character slot goes to, in order:
  ///   1. an FCT, when the partner wants to grant credit
  ///   2. the next queued character; N-Chars also wait for credit from the DUT
  ///   3. a NULL, while the link is started
  /// When the partner's link goes down the line drops to D = S = 0 and
  /// parity restarts, like a transmitter reset.
  class ds_tx;
    int port;
    virtual spw_serial_if vif;
    link_partner partner;
    realtime bit_period = 100ns; // 10 Mb/s
    bit mute;                    // hold D and S still: the DUT sees a disconnect

    protected spw_encoder_util encoder = new();
    protected bit last_d, last_s;
    protected spw_char pending[$];

    function new(int port, virtual spw_serial_if vif, link_partner partner);
      this.port = port;
      this.vif = vif;
      this.partner = partner;
    endfunction

    function void set_rate(real mbps);
      bit_period = 1000.0 / mbps * 1ns;
    endfunction

    /// Queues c and returns at once; c.sent is set when it is out
    function void queue(spw_char c);
      pending.push_back(c);
    endfunction

    /// Queues c ahead of everything else: a fault goes out at the next
    /// character slot, in the middle of whatever is being sent
    function void queue_first(spw_char c);
      pending.push_front(c);
    endfunction

    /// Drops every queued character, as if it had been sent: after a link
    /// drop, the rest of a packet must not start a new one
    function void flush();
      foreach (pending[i]) pending[i].sent = 1;
      pending.delete();
    endfunction

    /// Sends c and waits until it is out
    task send(spw_char c);
      queue(c);
      wait (c.sent);
    endtask

    task run();
      bit was_enabled = 0;
      spw_char fct = new(SPW_CHAR_FCT);
      spw_char null_char = new(SPW_CHAR_NULL);
      tx_reset();
      forever begin
        if (mute) begin
          #(bit_period);
          continue;
        end
        if (was_enabled && !partner.tx_enabled()) tx_reset();
        was_enabled = partner.tx_enabled();

        if (partner.tx_enabled() && partner.fct_wanted()) begin
          partner.fct_sent();
          send_char(fct);
        end
        else if (pending.size() > 0 && can_send(pending[0])) begin
          spw_char c = pending.pop_front();
          send_char(c);
          if (c.then_mute) mute = 1; // before anything else can go out
          c.sent = 1;
        end
        else if (partner.tx_enabled()) begin
          send_char(null_char);
        end
        else begin
          #(bit_period); // silent until the link starts
        end
      end
    endtask

    // takes the credit for an N-Char; time-codes only go out in Run
    protected function bit can_send(spw_char c);
      if (!partner.tx_enabled()) return 0;
      if (c.is_nchar()) return partner.take_tx_credit();
      if (c.typ == SPW_CHAR_TIMECODE) return partner.link_is_up();
      return 1;
    endfunction

    protected function void tx_reset();
      encoder.reset_state();
      last_d = 0;
      last_s = 0;
      vif.din <= 0;
      vif.sin <= 0;
    endfunction

    // NULL and TIMECODE get an injected parity error in their ESC
    protected task send_char(spw_char c);
      case (c.typ)
        SPW_CHAR_DATA: send_bits(10, encoder.encode_n_char(c.data, c.inject_parity_err));
        SPW_CHAR_EOP: send_ctl(encoder.encode_eop(c.inject_parity_err));
        SPW_CHAR_EEP: send_ctl(encoder.encode_eep(c.inject_parity_err));
        SPW_CHAR_FCT: send_ctl(encoder.encode_fct(c.inject_parity_err));
        SPW_CHAR_NULL: begin
          send_ctl(encoder.encode_esc(c.inject_parity_err));
          if (c.inject_esc_err) send_ctl(encoder.encode_esc(0));
          else send_ctl(encoder.encode_fct(0));
        end
        SPW_CHAR_TIMECODE: begin
          send_ctl(encoder.encode_esc(c.inject_parity_err));
          if (c.inject_esc_err) send_ctl(encoder.encode_esc(0));
          else send_bits(10, encoder.encode_n_char(c.data));
        end
        default: tb_log::fatal($sformatf("port%0d.tx", port), $sformatf("can't transmit %s", c.str()));
      endcase
    endtask

    protected task send_ctl(bit [0:3] bits);
      send_bits(4, {bits, 6'b0});
    endtask

    protected task send_bits(int size, bit [0:9] bits);
      for (int i = 0; i < size; i++) begin
        bit d = bits[i];
        bit s = (d == last_d) ? ~last_s : last_s;
        last_d = d;
        last_s = s;
        vif.din <= d;
        vif.sin <= s;
        #(bit_period);
      end
    endtask
  endclass

  /// The far end of one DUT port: partner state machine, transmitter, and
  /// a receiver on each direction of the link
  class spw_port;
    int port;
    link_partner partner;
    ds_tx tx;
    ds_rx rx_from_dut; // feeds the partner
    ds_rx rx_to_dut;   // what the partner actually put on the wire

    function new(int port, virtual spw_serial_if vif);
      this.port = port;
      partner = new(port);
      tx = new(port, vif, partner);
      rx_from_dut = new(port, 1, vif);
      rx_to_dut = new(port, 0, vif);
      rx_from_dut.listeners.push_back(partner);
    endfunction

    /// l gets the characters of both directions
    function void add_listener(spw_char_listener l);
      rx_from_dut.listeners.push_back(l);
      rx_to_dut.listeners.push_back(l);
    endfunction

    task run();
      fork
        partner.run();
        tx.run();
        rx_from_dut.run();
        rx_to_dut.run();
      join_none
    endtask

    function bit link_up();
      return partner.link_is_up();
    endfunction

    /// Sends DATA bytes then an EOP (or EEP), returns when the end marker is out
    task send_packet(bit [7:0] bytes[$], bit eep = 0);
      spw_char c;
      foreach (bytes[i]) begin
        c = new(SPW_CHAR_DATA, bytes[i]);
        tx.queue(c);
      end
      c = new(eep ? SPW_CHAR_EEP : SPW_CHAR_EOP);
      tx.send(c);
    endtask
  endclass

endpackage
