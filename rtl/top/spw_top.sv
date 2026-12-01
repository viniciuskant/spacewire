module spw_top #(
    parameter int N_PORTS = 4,
    parameter int RX_AW   = 6,
    parameter int TX_AW   = 6
)(
    // Clocks e resets
    input  logic clk_sys,
    input  logic clk_tx,
    input  logic rst_sys_n,
    input  logic rst_tx_n,

    // Interfaces físicas SpaceWire
    input  logic [N_PORTS:1] spw_d_i,
    input  logic [N_PORTS:1] spw_s_i,
    output logic [N_PORTS:1] spw_d_o,
    output logic [N_PORTS:1] spw_s_o,

    // Controle dos links
    input  logic [N_PORTS:1] link_start_i,
    input  logic [N_PORTS:1] auto_start_i,
    input  logic [N_PORTS:1] link_disable_i,
    input  logic [N_PORTS:1][6:0] run_div_i,

    // Time-code
    input  logic tc_en_i,

    // Tabela de rotas
    input  logic tbl_wr_en_i,
    input  logic [7:0] tbl_addr_i,
    input  logic [$clog2(N_PORTS+1)-1:0] tbl_port_i,
    input  logic tbl_valid_i,

    // Status
    output logic [N_PORTS:1] link_run_o,
    output logic [N_PORTS:1] link_error_o,

    output logic [N_PORTS:0] err_route_o,
    output logic [N_PORTS:0] out_busy_o,

    output logic [N_PORTS:1][2:0] link_state_o
);

    import spw_pkg::*;

    // ------------------------------------------------
    // Sinais entre codecs e router
    // ------------------------------------------------

    logic [N_PORTS:1][8:0] rx_data;
    logic [N_PORTS:1]      rx_empty;
    logic [N_PORTS:1]      rx_rd_en;
    logic [N_PORTS:1]      rx_valid;

    logic [N_PORTS:1][8:0] tx_data;
    logic [N_PORTS:1]      tx_full;
    logic [N_PORTS:1]      tx_wr_en;

    // Time-code
    logic [N_PORTS:1]      tc_got;
    logic [N_PORTS:1][7:0] tc_rx;

    logic [N_PORTS:1]      tc_send;
    logic [7:0]            tc_tx;
    logic [5:0]            tc_reg;

    // ------------------------------------------------
    // Instância do router
    // ------------------------------------------------

    spw_router #(
        .N_PORTS(N_PORTS)
    ) u_router (
        .clk          (clk_sys),
        .rst_n        (rst_sys_n),

        .in_data_i    (rx_data),
        .in_empty_i   (rx_empty),
        .in_rd_en_o   (rx_rd_en),

        .out_data_o   (tx_data),
        .out_full_i   (tx_full),
        .out_wr_en_o  (tx_wr_en),

        .link_run_i   (link_run_o),

        .tc_en_i      (tc_en_i),
        .tc_got_i     (tc_got),
        .tc_rx_i      (tc_rx),
        .tc_send_o    (tc_send),
        .tc_tx_o      (tc_tx),
        .tc_reg_o     (tc_reg),

        .tbl_wr_en_i  (tbl_wr_en_i),
        .tbl_addr_i   (tbl_addr_i),
        .tbl_port_i   (tbl_port_i),
        .tbl_valid_i  (tbl_valid_i),

        .err_route_o  (err_route_o),
        .out_busy_o   (out_busy_o)
    );

    // ------------------------------------------------
    // Instâncias dos codecs
    // ------------------------------------------------
    for (genvar p = 1; p <= N_PORTS; p++) begin : g_codec

        e_link_state link_state;

        codec #(
            .RX_AW(RX_AW),
            .TX_AW(TX_AW)
        ) u_codec (

            // Clocks e resets
            .i_sys_clk       (clk_sys),
            .i_tx_clk        (clk_tx),
            .i_sys_rstn      (rst_sys_n),
            .i_tx_rstn       (rst_tx_n),

            // Interface física
            .i_D             (spw_d_i[p]),
            .i_S             (spw_s_i[p]),
            .o_D             (spw_d_o[p]),
            .o_S             (spw_s_o[p]),

            // TX: router -> codec
            .i_tx_wr         (tx_wr_en[p]),
            .i_tx_wdata      (tx_data[p]),
            .o_tx_full       (tx_full[p]),

            // RX: codec -> router
            .i_rx_rd         (rx_rd_en[p]),
            .o_rx_rdata      (rx_data[p]),
            .o_rx_valid      (rx_valid[p]),

            // Time-code
            .i_tick          (tc_send[p]),
            .i_timecode      (tc_tx),
            .o_tick          (tc_got[p]),
            .o_timecode      (tc_rx[p]),

            // Controle de link
            .i_link_start    (link_start_i[p]),
            .i_auto_start    (auto_start_i[p]),
            .i_link_disable  (link_disable_i[p]),
            .i_run_div       (run_div_i[p]),

            // Status
            .o_link_state    (link_state),
            .o_link_run      (link_run_o[p]),
            .o_link_error    (link_error_o[p])
        );

        assign rx_empty[p] = ~rx_valid[p];
        assign link_state_o[p] = link_state;

    end

endmodule