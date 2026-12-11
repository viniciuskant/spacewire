import spw_pkg::*;

// this module chooses which characters to send to the
// serializer, according to the priority rule:
// TC > FCT > NCHAR > NULL.
// idle NULLs are generated directly in the serializer, so we
// ignore them here, but the first NULL is sent through here
// so we can return the acknowledgement to the FSM
// CDC: It communicates with the serializer through
// the asynchronous FIFO, so this module stays in the
// system domain.
module tx_selector (
    input i_sys_clk,
    input i_sys_rstn,
    input i_tx_enable,

    input i_link_connecting,
    input i_link_run,
    input i_fct_due,
    input i_tc_valid,
    input [7:0] i_tc_data,
    input i_nchar_valid,
    input [8:0] i_nchar_data,
    input i_has_credit,
    input i_wr_ready,
    output o_wr_valid,
    output logic [2:0] o_wr_payload_type,
    output logic [7:0] o_wr_payload,
    // goes to the FSM
    output logic o_sent_fct,
    output logic o_sent_null,

    output o_fct_accept,
    output o_tc_accept,
    output o_nchar_accept
);
wire fct_ok = i_fct_due && (i_link_connecting || i_link_run);
wire tc_ok = i_tc_valid && i_link_run;
wire nchar_ok = i_nchar_valid && i_has_credit && i_link_run;
wire null_due = i_tx_enable && !o_sent_null;

// one-hot grant
wire grant_tc = tc_ok;
wire grant_fct = !tc_ok && fct_ok;
wire grant_nchar = !tc_ok && !fct_ok && nchar_ok;
wire grant_null = !tc_ok && !fct_ok && !nchar_ok && null_due;


assign o_wr_valid = grant_tc || grant_fct || grant_nchar || grant_null;

always_comb begin
    o_wr_payload = 0;
    o_wr_payload_type = 0;
    if (grant_tc) begin
        o_wr_payload_type = PAYLOAD_TC;
        o_wr_payload = i_tc_data;
    end else if (grant_fct) begin
        o_wr_payload_type = PAYLOAD_FCT;
    end else if (grant_nchar) begin
        if (!i_nchar_data[8]) begin // it's a data NCHAR
            o_wr_payload_type = PAYLOAD_DATA;
            o_wr_payload = i_nchar_data[7:0];
        end else if (!i_nchar_data[0]) o_wr_payload_type = PAYLOAD_EOP;
        else o_wr_payload_type = PAYLOAD_EEP;
    end else if (grant_null) begin
        o_wr_payload_type = PAYLOAD_NULL;
    end
end

wire null_accept = i_wr_ready && grant_null;

always @(posedge i_sys_clk or negedge i_sys_rstn) begin
    if (!i_sys_rstn) begin
        o_sent_fct <= 0;
        o_sent_null <= 0;
    end else if (!i_tx_enable) begin
        o_sent_fct <= 0;
        o_sent_null <= 0;
    end else begin
        o_sent_fct <= o_sent_fct | o_fct_accept;
        o_sent_null <= o_sent_null | null_accept;
    end
end

assign o_fct_accept = i_wr_ready && grant_fct;
assign o_nchar_accept = i_wr_ready && grant_nchar;
assign o_tc_accept = i_wr_ready && grant_tc;
endmodule
