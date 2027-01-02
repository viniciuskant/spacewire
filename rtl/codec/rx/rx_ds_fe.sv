// RX DS front-end. Contains the clock recovery logic
// and the capture flops. 

module rx_ds_fe (
    input i_D,
    input i_S,
    input i_rx_rstn,
    input i_test_mode,    // 1 during scan test, static
    input i_test_clk,     // tester-controlled clock
    output o_rx_clk,
    output logic [1:0] o_pair,
    output logic o_pair_valid
);

`ifdef SYNTHESIS
    wire ds_xor;
    wire ds_dly;
    wire clk_mux;

    EO2JIX1 u_xor (
        .A (i_D),
        .B (i_S),
        .Q (ds_xor)
    );

    // delays the recovered clock so D settles at the capture flops before the
    // edge it carries (condition 1 in ds_rx_fe.tcl): 0.31-0.34 ns at the fast
    // corner, 0.75 ns at the slow one. Kept by ds_rx_fe::impl.
    DLY1JIX1 u_dly (
        .A (ds_xor),
        .Q (ds_dly)
    );

    // scan test: i_test_mode selects the tester clock. Kept by
    // ds_rx_fe::impl; its delay is part of the RX clock latency.
    MU2JIX1 u_clk_mux (
        .IN0 (ds_dly),
        .IN1 (i_test_clk),
        .S   (i_test_mode),
        .Q   (clk_mux)
    );

    BUFJIX4 u_buf (
        .A (clk_mux),
        .Q (o_rx_clk)
    );
`else
    assign o_rx_clk = i_test_mode ? i_test_clk : (i_D ^ i_S);
`endif


logic d_pos;    // bit captured on the rising edge (earlier bit of a pair)
logic d_neg;    // bit captured on the falling edge (later bit of a pair)
logic primed;   // first rising-edge bit has been captured

always_ff @(negedge o_rx_clk or negedge i_rx_rstn)
    if (!i_rx_rstn) d_neg <= 1'b0;
    else            d_neg <= i_D;

always_ff @(posedge o_rx_clk or negedge i_rx_rstn)
    if (!i_rx_rstn) begin
        d_pos      <= 1'b0;
        primed     <= 1'b0;
        o_pair       <= '0;
        o_pair_valid <= 1'b0;
    end else begin
        d_pos      <= i_D;
        primed     <= 1'b1;
        o_pair       <= {d_neg, d_pos};   // {later, earlier}
        o_pair_valid <= primed;
    end

endmodule