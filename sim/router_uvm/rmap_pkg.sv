package rmap_pkg;
  import uvm_pkg::*;
  import spw_defines_pkg::*;
  import ds_item_pkg::*;
  import spw_pkt_pkg::*;
  `include "uvm_macros.svh"

  // command field, instruction bits [5:2]: write, verify, reply, increment
  parameter bit [3:0] RMAP_READ_SINGLE = 4'b0010;
  parameter bit [3:0] RMAP_READ_INC    = 4'b0011;
  parameter bit [3:0] RMAP_RMW         = 4'b0111;
  parameter bit [3:0] RMAP_WRITE       = 4'b1110; // verified, with reply, single address

  parameter bit [1:0] RMAP_PKT_REPLY   = 2'b00;
  parameter bit [1:0] RMAP_PKT_COMMAND = 2'b01;

  // reply status codes used by the router (spec.adoc, "Replies")
  parameter int RMAP_ST_OK            = 0;
  parameter int RMAP_ST_UNUSED        = 2;
  parameter int RMAP_ST_KEY           = 3;
  parameter int RMAP_ST_DATA_CRC      = 4;
  parameter int RMAP_ST_EARLY_EOP     = 5;
  parameter int RMAP_ST_TOO_MUCH_DATA = 6;
  parameter int RMAP_ST_EARLY_EEP     = 7;
  parameter int RMAP_ST_NOT_AUTH      = 10;
  parameter int RMAP_ST_RMW_LENGTH    = 11;
  parameter int RMAP_ST_TARGET_LA     = 12;

  /// RMAP CRC-8 ([RMAP] annex A): polynomial x^8 + x^2 + x + 1, initial 0,
  /// bits taken LSB first (the reflected form, CRC of 0x01 is 0x91).
  /// msb_first selects the same polynomial MSB first, which is what
  /// rtl/rmap/rmap_crc8.sv computes today (plusarg +RMAP_CRC_MSB_FIRST).
  class rmap_crc;
    static bit msb_first = 0;

    static function bit [7:0] calc(bit [7:0] b[$]);
      bit [7:0] c = 0;
      foreach (b[i]) begin
        c ^= b[i];
        repeat (8) begin
          if (msb_first)
            c = c[7] ? (c << 1) ^ 8'h07 : c << 1;
          else
            c = c[0] ? (c >> 1) ^ 8'hE0 : c >> 1;
        end
      end
      return c;
    endfunction
  endclass

  /// An RMAP command as it enters the router: target path bytes, then the
  /// CRC-covered header from the target logical address on, header CRC,
  /// data and data CRC (writes and read-modify-write), EOP.
  ///
  /// The error knobs change the bytes after they are built, so the CRCs
  /// stay right unless a knob breaks them.
  class rmap_cmd extends uvm_object;
    `uvm_object_utils(rmap_cmd)

    bit [7:0] target_path[$] = '{8'h00}; // path address 0: configuration port
    bit [7:0] target_la = 8'hFE;
    bit [7:0] protocol_id = 8'h01;
    bit [1:0] pkt_type = RMAP_PKT_COMMAND;
    bit [3:0] cmd;
    bit [7:0] key;
    bit [7:0] reply_addr[$];   // 0, 4, 8 or 12 bytes
    bit [7:0] initiator_la;
    bit [15:0] tid;
    bit [7:0] ext_addr = 0;
    bit [31:0] addr;           // byte address
    bit [23:0] data_len;
    bit [7:0] data[$];         // write data; data then mask for read-modify-write

    // error injection
    bit [7:0] hdr_crc_xor = 0;
    bit [7:0] data_crc_xor = 0;
    bit [7:0] extra[$];        // sent after the data CRC (too much data)
    int cut_at = -1;           // keep only the first cut_at bytes, then end the packet
    bit end_eep = 0;           // end with EEP instead of EOP

    function new(string name = "rmap_cmd");
      super.new(name);
    endfunction

    function bit is_write();
      return cmd[3];
    endfunction

    // carries data and a data CRC
    function bit has_data();
      return cmd[3] || cmd == RMAP_RMW;
    endfunction

    function bit [7:0] instruction();
      return {pkt_type, cmd, 2'(reply_addr.size() / 4)};
    endfunction

    // bytes covered by the header CRC
    function void header(output bit [7:0] h[$]);
      h = {target_la, protocol_id, instruction(), key};
      h = {h, reply_addr};
      h = {h, initiator_la, tid[15:8], tid[7:0], ext_addr,
           addr[31:24], addr[23:16], addr[15:8], addr[7:0],
           data_len[23:16], data_len[15:8], data_len[7:0]};
    endfunction

    function void to_bytes(output bit [7:0] b[$], output ds_char_kind_e term);
      bit [7:0] h[$];
      header(h);
      b = {target_path, h};
      b.push_back(rmap_crc::calc(h) ^ hdr_crc_xor);
      if (has_data()) begin
        b = {b, data};
        b.push_back(rmap_crc::calc(data) ^ data_crc_xor);
      end
      b = {b, extra};
      if (cut_at >= 0 && cut_at < b.size()) begin
        if (cut_at == 0) b.delete();
        else b = b[0:cut_at-1];
      end
      term = end_eep ? SPW_CHAR_EEP : SPW_CHAR_EOP;
    endfunction

    // index of the first data byte in to_bytes(): path, header, header CRC
    function int data_start();
      return target_path.size() + 15 + reply_addr.size() + 1;
    endfunction

    // data bytes in a successful reply
    function int reply_data_len();
      if (cmd == RMAP_RMW) return data_len / 2;
      return is_write() ? 0 : data_len;
    endfunction

    virtual function string convert2string();
      return $sformatf("RMAP cmd %04b type %02b tid %04h addr %0h ext %0h len %0h key %02h reply addr %p",
                       cmd, pkt_type, tid, addr, ext_addr, data_len, key, reply_addr);
    endfunction
  endclass

  /// A reply, parsed and checked against the command that caused it. The
  /// reply address has been used up by the router, so the reply starts at
  /// the initiator logical address.
  class rmap_reply extends uvm_object;
    `uvm_object_utils(rmap_reply)

    spw_packet_item pkt;
    bit [7:0] status;
    bit [7:0] data[$];
    string err; // empty when the reply is well formed

    function new(string name = "rmap_reply");
      super.new(name);
    endfunction

    function bit [31:0] word(int i);
      return {data[4*i], data[4*i+1], data[4*i+2], data[4*i+3]};
    endfunction

    static function rmap_reply parse(spw_packet_item pkt, rmap_cmd c);
      rmap_reply r = rmap_reply::type_id::create("reply");
      bit [7:0] b[$] = pkt.data;
      r.pkt = pkt;
      if (b.size() >= 4) r.status = b[3];

      if (pkt.eep) r.add_err("ended by an EEP");
      if (b.size() < 8) begin
        r.add_err($sformatf("%0d bytes, too short", b.size()));
        return r;
      end
      r.check("initiator logical address", b[0], c.initiator_la);
      r.check("protocol identifier", b[1], 8'h01);
      r.check("instruction", b[2], {RMAP_PKT_REPLY, c.cmd, 2'(c.reply_addr.size() / 4)});
      // [RMAP] copies the command's target logical address; with status 12
      // that address was wrong, and the spec does not say what is echoed
      if (r.status != RMAP_ST_TARGET_LA)
        r.check("target logical address", b[4], c.target_la);
      r.check("transaction ID MS", b[5], c.tid[15:8]);
      r.check("transaction ID LS", b[6], c.tid[7:0]);

      if (c.is_write()) begin
        if (b.size() != 8) r.add_err($sformatf("write reply has %0d bytes, expected 8", b.size()));
        r.check("header CRC", b[7], rmap_crc::calc(b[0:6]));
      end
      else if (r.status == RMAP_ST_OK) begin
        int len = c.reply_data_len();
        if (b.size() < 12) begin
          r.add_err($sformatf("read reply has %0d bytes, too short", b.size()));
          return r;
        end
        r.check("reserved", b[7], 8'h00);
        if ({b[8], b[9], b[10]} != 24'(len))
          r.add_err($sformatf("data length %0d, expected %0d", {b[8], b[9], b[10]}, len));
        r.check("header CRC", b[11], rmap_crc::calc(b[0:10]));
        if (b.size() != 13 + len) begin
          r.add_err($sformatf("read reply has %0d bytes, expected %0d", b.size(), 13 + len));
          return r;
        end
        if (len > 0) r.data = b[12:12+len-1];
        r.check("data CRC", b[12+len], rmap_crc::calc(r.data));
      end
      // a failed read: the spec does not define the rest of the reply
      return r;
    endfunction

    protected function void check(string what, bit [7:0] got, bit [7:0] exp);
      if (got != exp) add_err($sformatf("%s %02h, expected %02h", what, got, exp));
    endfunction

    protected function void add_err(string s);
      err = (err == "") ? s : {err, "; ", s};
    endfunction
  endclass

  /// Sends a list of bytes as DATA characters, then an EOP or EEP
  class rmap_bytes_seq extends uvm_sequence #(ds_base_item);
    `uvm_object_utils(rmap_bytes_seq)

    bit [7:0] bytes[$];
    ds_char_kind_e term = SPW_CHAR_EOP;

    function new(string name = "rmap_bytes_seq");
      super.new(name);
    endfunction

    virtual task body();
      foreach (bytes[i]) send(SPW_CHAR_DATA, bytes[i]);
      send(term);
    endtask

    protected task send(ds_char_kind_e k, bit [7:0] d = 0);
      ds_char_item c = ds_char_item::type_id::create("c");
      start_item(c);
      c.typ = k;
      c.data = d;
      finish_item(c);
    endtask
  endclass

  /// RMAP initiator on the DUT's SpaceWire ports. Commands go in through a
  /// port's partner and the reply is expected back on the same port: the
  /// default reply address is the path {0, 0, 0, port}.
  ///
  /// Every packet the DUT sends is written here; one that is not the reply
  /// being waited for is a uvm_error. One transaction at a time.
  class rmap_master extends uvm_subscriber #(spw_packet_item);
    `uvm_component_utils(rmap_master)

    uvm_sequencer #(ds_base_item) sqr[]; // indexed by DUT port, set by the env
    int via_port = 1;
    bit [7:0] key = 8'hAA;
    bit [7:0] initiator_la = 8'h40;
    realtime char_time = 1us;   // one N-Char at 10 Mb/s, for reply timeouts
    realtime reply_slack = 200us;

    protected bit [15:0] next_tid = 1;
    protected mailbox #(spw_packet_item) rx_mb = new();
    protected semaphore lock = new(1);

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void write(spw_packet_item t);
      if (t.from_dut) void'(rx_mb.try_put(t));
    endfunction

    /// A command with the master's key, initiator and a new transaction ID,
    /// replying on via_port
    function rmap_cmd new_cmd(bit [3:0] cmd, bit [31:0] addr, bit [23:0] len);
      rmap_cmd c = rmap_cmd::type_id::create("cmd");
      c.cmd = cmd;
      c.addr = addr;
      c.data_len = len;
      c.key = key;
      c.initiator_la = initiator_la;
      c.reply_addr = '{8'h00, 8'h00, 8'h00, 8'(via_port)};
      c.tid = next_tid++;
      return c;
    endfunction

    task send(rmap_cmd c, int port);
      rmap_bytes_seq s = rmap_bytes_seq::type_id::create("rmap_bytes");
      c.to_bytes(s.bytes, s.term);
      `uvm_info(get_type_name(), $sformatf("port %0d: %s", port, c.convert2string()), UVM_MEDIUM)
      s.start(sqr[port]);
    endtask

    /// Sends c through port (0: via_port) and waits for its reply on the
    /// same port. r is null when no reply came; a malformed reply is a
    /// uvm_error and has r.err set.
    task transact(rmap_cmd c, output rmap_reply r, input int port = 0);
      spw_packet_item pkt;
      int p = port ? port : via_port;
      lock.get();
      flush_unexpected();
      send(c, p);
      wait_packet(reply_slack + (13 + c.reply_data_len()) * char_time, pkt);
      r = null;
      if (pkt != null) begin
        if (pkt.port != p)
          `uvm_error("RMAP", $sformatf("reply to tid %04h came out of port %0d, expected %0d: %s",
                                       c.tid, pkt.port, p, pkt.convert2string()))
        r = rmap_reply::parse(pkt, c);
        if (r.err != "")
          `uvm_error("RMAP", $sformatf("malformed reply to %s: %s (%s)", c.convert2string(), r.err, pkt.convert2string()))
      end
      lock.put();
    endtask

    /// Sends c and waits t: ok = 1 if the DUT sent nothing
    task expect_no_reply(rmap_cmd c, realtime t, output bit ok, input int port = 0);
      spw_packet_item pkt;
      lock.get();
      flush_unexpected();
      send(c, port ? port : via_port);
      wait_packet(t, pkt);
      ok = pkt == null;
      if (!ok)
        `uvm_info(get_type_name(), $sformatf("unexpected reply to %s: %s", c.convert2string(), pkt.convert2string()), UVM_LOW)
      flush_unexpected(0);
      lock.put();
    endtask

    // status: the reply status, or -1 without a (well formed) reply
    task reg_read(int unsigned word, output bit [31:0] data, output int status);
      bit [31:0] w[$];
      reg_read_inc(word, 1, w, status, RMAP_READ_SINGLE);
      data = (w.size() > 0) ? w[0] : 'x;
    endtask

    task reg_read_inc(int unsigned word, int unsigned n, output bit [31:0] w[$], output int status,
                  input bit [3:0] cmd = RMAP_READ_INC);
      rmap_reply r;
      transact(new_cmd(cmd, word * 4, n * 4), r);
      w.delete();
      status = reply_status(r);
      if (status == RMAP_ST_OK)
        for (int i = 0; i < n; i++) w.push_back(r.word(i));
    endtask

    task reg_write(int unsigned word, bit [31:0] data, output int status);
      rmap_reply r;
      rmap_cmd c = new_cmd(RMAP_WRITE, word * 4, 4);
      c.data = '{data[31:24], data[23:16], data[15:8], data[7:0]};
      transact(c, r);
      status = reply_status(r);
    endtask

    task reg_rmw(int unsigned word, bit [31:0] data, bit [31:0] mask, output bit [31:0] old, output int status);
      rmap_reply r;
      rmap_cmd c = new_cmd(RMAP_RMW, word * 4, 8);
      c.data = '{data[31:24], data[23:16], data[15:8], data[7:0],
                 mask[31:24], mask[23:16], mask[15:8], mask[7:0]};
      transact(c, r);
      status = reply_status(r);
      old = (status == RMAP_ST_OK) ? r.word(0) : 'x;
    endtask

    static function int reply_status(rmap_reply r);
      return (r == null || r.err != "") ? -1 : int'(r.status);
    endfunction

    /// Reports packets the DUT sent that nobody waited for
    function void flush_unexpected(bit report = 1);
      spw_packet_item pkt;
      while (rx_mb.try_get(pkt))
        if (report) `uvm_error("RMAP", $sformatf("unexpected packet from the DUT: %s", pkt.convert2string()))
    endfunction

    virtual function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      flush_unexpected();
    endfunction

    protected task wait_packet(realtime tmo, output spw_packet_item pkt);
      spw_packet_item got;
      fork
        begin
          fork
            rx_mb.get(got);
            #(tmo);
          join_any
          disable fork;
        end
      join
      pkt = got;
    endtask
  endclass
endpackage
