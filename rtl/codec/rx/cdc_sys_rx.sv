module cdc_sys_rx (
    // ----- RX domain ----- 
    input i_rx_clk, // recovered clock
    // functional RX reset (a clk_sys flop), the only reset of the RX
    // domain. Resets both sides of the counters and FIFOs: the decoder
    // feeding them is cleared by this reset, so their state must be too,
    // or its assertion near an RX clock edge can split their pointers.
    input i_rx_rstn,

    // FSM signals, all sticky
    input i_rx_got_null, 
    input i_rx_got_nchar, 
    input i_rx_got_timecode, 
    input i_rx_parity_error,
    input i_rx_esc_error,
    input i_rx_fifo_overflow,

    // pulsed when FCT is received
    input i_rx_inc_fct,

    // NCHAR async FIFO
    input i_rx_nchar_wr,
    input [8:0] i_rx_nchar,
    output o_rx_nchar_full, // asynchronous FIFO full, RX must generate error
    // TIMECODE async FIFO
    input i_rx_timecode_wr,
    input [7:0] i_rx_timecode,
    output o_rx_timecode_full,


    // ----- System domain -----
    input i_sys_clk,
    input i_sys_rstn,

    output [3:0] o_sys_fct_delta, // 4 bits, can have 2 FCTs in one system cycle
    output [3:0] o_sys_activity_pos_count, // how many RX clock rising edges since last system clock
    output [3:0] o_sys_activity_neg_count, // how many RX clock falling edges since last system clock
    // separate signals for state-machine, sticky levels
    output o_sys_got_null,
    output o_sys_got_nchar,
    output o_sys_got_timecode,
    output o_sys_parity_error,
    output o_sys_esc_error,
    output o_sys_fifo_overflow,

    // NCHAR async FIFO
    input i_sys_nchar_read, // assert to pop nchar from FIFO
    output o_sys_nchar_valid, // FIFO not empty
    output [8:0] o_sys_nchar,
    // TIMECODE async FIFO
    input i_sys_timecode_read, // assert to pop nchar from FIFO
    output o_sys_timecode_valid, // FIFO not empty
    output [7:0] o_sys_timecode
);

sync_gray #(.WIDTH(4)) u_gray_fct (
    .i_w_clk(i_rx_clk),
    .i_w_rstn(i_rx_rstn),
    .i_inc(i_rx_inc_fct),
    .i_r_clk(i_sys_clk),
    .i_r_rstn(i_rx_rstn),
    .o_delta(o_sys_fct_delta)
);
// if RX is clocked, we got a bit, so
// `i_inc` can be 1
sync_gray #(.WIDTH(4)) u_gray_act_pos (
    .i_w_clk(i_rx_clk),
    .i_w_rstn(i_rx_rstn),
    .i_inc(1'b1),
    .i_r_clk(i_sys_clk),
    .i_r_rstn(i_rx_rstn),
    .o_delta(o_sys_activity_pos_count)
);
sync_gray #(.W_NEGEDGE(1), .WIDTH(4)) u_gray_act_neg (
    .i_w_clk(i_rx_clk),
    .i_w_rstn(i_rx_rstn),
    .i_inc(1'b1),
    .i_r_clk(i_sys_clk),
    .i_r_rstn(i_rx_rstn),
    .o_delta(o_sys_activity_neg_count)
);

sync_2ff u_2ff_got_null (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_got_null),
    .sync_data(o_sys_got_null)
);
sync_2ff u_2ff_got_nchar (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_got_nchar),
    .sync_data(o_sys_got_nchar)
);
sync_2ff u_2ff_got_timecode (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_got_timecode),
    .sync_data(o_sys_got_timecode)
);
sync_2ff u_2ff_parity_error (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_parity_error),
    .sync_data(o_sys_parity_error)
);
sync_2ff u_2ff_esc_error (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_esc_error),
    .sync_data(o_sys_esc_error)
);
sync_2ff u_2ff_fifo_overflow (
    .clk_dest(i_sys_clk),
    .rst_n(i_sys_rstn),
    .async_data(i_rx_fifo_overflow),
    .sync_data(o_sys_fifo_overflow)
);

wire nchar_empty;
assign o_sys_nchar_valid = !nchar_empty;
async_fifo #(.DSIZE(9), .ASIZE(3)) u_afifo_nchar (
    .i_wclk(i_rx_clk),
    .i_wrst_n(i_rx_rstn),
    .i_wr(i_rx_nchar_wr),
    .i_wdata(i_rx_nchar),
    .i_rclk(i_sys_clk),
    .i_rrst_n(i_rx_rstn),
    .i_rd(i_sys_nchar_read),
    .o_rdata(o_sys_nchar),
    .o_rempty(nchar_empty),
    .o_wfull(o_rx_nchar_full)
);

wire tc_empty;
assign o_sys_timecode_valid = !tc_empty;
async_fifo #(.DSIZE(8), .ASIZE(2)) u_afifo_tc (
    .i_wclk(i_rx_clk),
    .i_wrst_n(i_rx_rstn),
    .i_wr(i_rx_timecode_wr),
    .i_wdata(i_rx_timecode),
    .i_rclk(i_sys_clk),
    .i_rrst_n(i_rx_rstn),
    .i_rd(i_sys_timecode_read),
    .o_rdata(o_sys_timecode),
    .o_rempty(tc_empty),
    .o_wfull(o_rx_timecode_full)
);

endmodule
