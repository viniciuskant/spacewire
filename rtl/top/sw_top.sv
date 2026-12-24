module sw_top #(
    parameter int N_PORTS = 4,
    parameter int RX_AW   = 6,
    parameter int TX_AW   = 6,
    // identidade (ROUTER_IDENTITY 0x101, DEVICE_MANUFACTURER_ID 0x105) e chave RMAP
    parameter logic [15:0] DESIGN_ID       = 16'h5357,
    parameter logic [7:0]  VERSION_MAJOR   = 8'd1,
    parameter logic [7:0]  VERSION_MINOR   = 8'd0,
    parameter logic [15:0] MANUFACTURER_ID = 16'h0000,
    parameter logic [7:0]  RST_DEST_KEY    = 8'hAA   // DESTINATION_KEY (0x109) após o reset
)(
    // Clocks e resets
    input  logic clk_sys,
    input  logic clk_tx,
    input  logic rstn,

    // Interfaces físicas SpaceWire
    input  logic [N_PORTS:1] i_D,
    input  logic [N_PORTS:1] i_S,
    output logic [N_PORTS:1] o_D,
    output logic [N_PORTS:1] o_S,

    // DFT
    input  logic i_test_mode,
    input  logic i_test_clk
);

    import spw_pkg::*;

    localparam int PW = $clog2(N_PORTS + 1);


    // ====================================================
    // Sinais entre codecs e switch
    // ====================================================

    logic [N_PORTS:1][8:0] rx_data;
    logic [N_PORTS:1]      rx_empty;
    logic [N_PORTS:1]      rx_rd_en;
    logic [N_PORTS:1]      rx_valid;

    logic [N_PORTS:1][8:0] tx_data;
    logic [N_PORTS:1]      tx_full;
    logic [N_PORTS:1]      tx_wr_en;

    // ====================================================
    // Time-code
    // ====================================================

    logic [N_PORTS:1]      tc_got;
    logic [N_PORTS:1][7:0] tc_rx;

    logic [N_PORTS:1]      tc_send;
    logic [7:0]            tc_tx;
    logic [5:0]            tc_reg;

    // ====================================================
    // Porta 0 - RMAP
    // ====================================================

    logic [8:0] cfg_out_data;
    logic       cfg_out_wr_en;
    logic       cfg_out_full;

    logic [8:0] cfg_in_data;
    logic       cfg_in_empty;
    logic       cfg_in_rd_en;

    logic       spw_rx_ready;
    logic       spw_tx_valid;

    // ====================================================
    // Banco de registradores RMAP
    // ====================================================

    logic [8:0]  reg_bank_addr;
    logic [31:0] reg_bank_w_data;
    logic        reg_bank_w_en;

    logic [31:0] reg_bank_r_data;
    logic        reg_bank_r_en;

    // Controle dos links (registradores das portas)
    logic [N_PORTS:1]      link_disable;
    logic [N_PORTS:1]      link_start;
    logic [N_PORTS:1]      link_autostart;
    logic [N_PORTS:1][6:0] link_run_div;
    logic                  tc_en;           // TIME_CODE_ENABLE (0x107)

    // Estado dos links: só pelos registradores das portas (RMAP)
    logic [N_PORTS:1][2:0] link_state;
    logic [N_PORTS:1]      link_err_disconnect;
    logic [N_PORTS:1]      link_err_parity;
    logic [N_PORTS:1]      link_err_esc;
    logic [N_PORTS:1]      link_err_credit;
    // verilator lint_off UNUSEDSIGNAL
    logic [N_PORTS:1]      link_error;      // OR das causas: só para monitoração (testbenches)
    // verilator lint_on UNUSEDSIGNAL
    logic [N_PORTS:0]      err_route;

    // ====================================================
    // Sinais internos do switch
    // ====================================================

    logic [N_PORTS:0][8:0] all_in_data;
    logic [N_PORTS:0]      all_in_empty;
    logic [N_PORTS:0]      all_in_rd_en;

    logic [N_PORTS:0][8:0] all_out_data;
    logic [N_PORTS:0]      all_out_full;
    logic [N_PORTS:0]      all_out_wr_en;

    logic [N_PORTS:0]      link_run;
    logic [N_PORTS:1]      link_run_codec;



    // Entradas da crossbar
    logic [N_PORTS:0]             ic_wvalid;
    logic [N_PORTS:0][8:0]        ic_wdata;
    logic [N_PORTS:0][PW-1:0]     ic_dest;
    logic [N_PORTS:0][N_PORTS:0]  ic_req;
    logic [N_PORTS:0]             ic_gnt;

    // Crossbar e árbitros

    // verilator lint_off UNUSEDSIGNAL
    logic [N_PORTS:0][N_PORTS:0] arb_req;    // linha j = pedidos para a saída j
    logic [N_PORTS:0][N_PORTS:0] arb_gnt;    // linha j = gnt_o do árbitro j
    logic [N_PORTS:0][PW-1:0]     arb_owner;
    // verilator lint_on UNUSEDSIGNAL

    // TODO me perdi, ver para onde vai
    logic [N_PORTS:0] out_busy_o;


    // Tabela de rotas (lookup_arb -> porta B da SRAM)
    logic [N_PORTS:0]        lookup_request;
    logic [N_PORTS:0]        lookup_ready;
    logic [N_PORTS:0][7:0]   lookup_addr;
    logic [PW-1:0]           lookup_port;   // compartilhado, vale no lookup_ready
    logic                    lookup_valid;
    logic                    lookup_delete_hdr;

    logic [7:0]              sram_lookup_addr;
    logic                    sram_lookup_ren;
    logic [31:0]             sram_lookup_data;

    // ====================================================
    // Integração da porta 0 com as portas físicas
    // ====================================================

    assign all_in_data  = {rx_data, cfg_in_data};
    assign all_in_empty = {rx_empty, cfg_in_empty};

    assign all_out_full = {tx_full, cfg_out_full};


    // A porta 0 não tem link: está sempre em Run. Fifo do RMAP cheia é controle de
    // fluxo (cfg_out_full), não link caído; com spw_rx_ready aqui o sw_in_ctrl
    // descartava/cortava com EEP os comandos que chegavam com o RMAP ocupado.
    assign link_run = {link_run_codec, 1'b1};

    assign {rx_rd_en, cfg_in_rd_en}   = all_in_rd_en;
    assign {tx_data, cfg_out_data}    = all_out_data;
    assign {tx_wr_en, cfg_out_wr_en}  = all_out_wr_en;

    assign cfg_out_full = !spw_rx_ready;
    assign cfg_in_empty = !spw_tx_valid;

    // ====================================================
    // Memória do roteador e tabela de rotas
    // ====================================================

    wire sys_rstn, tx_rstn;
    reset_sync u_rst_sys (
        .i_clk(clk_sys),
        .i_rstn(rstn),
        .i_test_mode(i_test_mode),
        .o_rstn(sys_rstn)
    );
    reset_sync u_rst_tx (
        .i_clk(clk_tx),
        .i_rstn(rstn),
        .i_test_mode(i_test_mode),
        .o_rstn(tx_rstn)
    );

    lookup_arb #(
        .N_PORTS(N_PORTS)
    ) u_lookup (
        .clk(clk_sys),
        .rstn(sys_rstn),

        .req(lookup_request),
        .addr(lookup_addr),
        .done(lookup_ready),
        .port(lookup_port),
        .port_valid(lookup_valid),
        .delete_hdr(lookup_delete_hdr),

        .lookup_addr(sram_lookup_addr),
        .lookup_ren(sram_lookup_ren),
        .lookup_data(sram_lookup_data)
    );

    mem_router #(
        .N_PORTS(N_PORTS),
        .ROUTER_IDENTITY({DESIGN_ID, VERSION_MAJOR, VERSION_MINOR}),
        .DEVICE_MANUFACTURER_ID(MANUFACTURER_ID)
    ) u_mem (
        .clk(clk_sys),
        .rstn(sys_rstn),

        .rmap_addr(reg_bank_addr),
        .rmap_wdata(reg_bank_w_data),
        .rmap_rdata(reg_bank_r_data),
        .rmap_ren(reg_bank_r_en),
        .rmap_wen(reg_bank_w_en),

        .lookup_addr(sram_lookup_addr),
        .lookup_ren(sram_lookup_ren),
        .lookup_data(sram_lookup_data),

        .link_state(link_state),
        .link_run(link_run_codec),
        .route_err(err_route),
        .link_err_credit(link_err_credit),
        .link_err_esc(link_err_esc),
        .link_err_parity(link_err_parity),
        .link_err_disconnect(link_err_disconnect),
        .link_disable(link_disable),
        .link_start(link_start),
        .link_autostart(link_autostart),
        .link_run_div(link_run_div),

        .tc_reg(tc_reg),
        .tc_en(tc_en)
    );

    // ====================================================
    // Controladores de entrada e árbitros de saída
    // ====================================================

    for (genvar i = 0; i <= N_PORTS; i++) begin : g_port

        assign lookup_addr[i] = all_in_data[i][7:0];

        // Controlador de entrada
        sw_in_ctrl #(
            .N_PORTS(N_PORTS),
            .MY_PORT(i)
        ) u_in (
            .clk(clk_sys),
            .rst_n(sys_rstn),

            .in_data_i(all_in_data[i]),
            .in_empty_i(all_in_empty[i]),
            .in_rd_en_o(all_in_rd_en[i]),

            .lookup_request_o(lookup_request[i]),
            .lookup_ready_read_i(lookup_ready[i]),
            .lookup_port_i(lookup_port),
            .lookup_valid_i(lookup_valid),
            .lookup_delete_hdr_i(lookup_delete_hdr),

            .link_run_i(link_run),
            .out_full_i(all_out_full),

            .req_o(ic_req[i]),
            .gnt_i(ic_gnt[i]),

            .dest_o(ic_dest[i]),
            .wvalid_o(ic_wvalid[i]),
            .wdata_o(ic_wdata[i]),

            .err_o(err_route[i])
        );

        sw_out_arb #(.N_PORTS(N_PORTS)) u_arb (
            .clk(clk_sys),
            .rst_n(sys_rstn),
        
            .req_i(arb_req[i]),
        
            .wr_en_i(all_out_wr_en[i]),
            .wr_marker_i(all_out_data[i][8]),  // EOP/EEP solta a saída
        
            .gnt_o(arb_gnt[i]),
            .busy_o(out_busy_o[i]),
            .owner_o(arb_owner[i])
        );

    end   

    // ====================================================
    // Crossbar
    // ====================================================

    sw_crossbar #(
        .N_PORTS(N_PORTS)
    ) u_xbar (
        .wvalid_i(ic_wvalid),
        .wdata_i(ic_wdata),
        .dest_i(ic_dest),
        .req_i(ic_req),

        .gnt_i(arb_gnt),
        .out_wr_en_o(all_out_wr_en),
        .out_data_o(all_out_data),

        .req_col_o(arb_req),
        .gnt_in_o(ic_gnt)
    );

    // ====================================================
    // Unidade de time-code
    // ====================================================

    sw_tc_unit #(
        .N_PORTS(N_PORTS)
    ) u_tc (
        .clk(clk_sys),
        .rst_n(sys_rstn),

        .tc_en_i(tc_en),
        .link_run_i(link_run_codec),

        .tc_got_i(tc_got),
        .tc_rx_i(tc_rx),

        .tc_send_o(tc_send),
        .tc_tx_o(tc_tx),
        .tc_reg_o(tc_reg)
    );

    // ====================================================
    // Porta 0 - RMAP
    // ====================================================

    coded_port_zero #(
        .RST_DEST_KEY(RST_DEST_KEY)
    ) u_port0 (
        .clk(clk_sys),
        .rst_n(sys_rstn),

        .spw_rx_data(cfg_out_data),
        .spw_rx_valid(cfg_out_wr_en),
        .spw_rx_ready(spw_rx_ready),

        .spw_tx_data(cfg_in_data),
        .spw_tx_valid(spw_tx_valid),
        .spw_tx_ready(cfg_in_rd_en),

        .reg_bank_addr(reg_bank_addr),
        .reg_bank_w_data(reg_bank_w_data),
        .reg_bank_w_en(reg_bank_w_en),

        .reg_bank_r_data(reg_bank_r_data),
        .reg_bank_r_en(reg_bank_r_en)
    );

    // ====================================================
    // Codecs das portas físicas
    // ====================================================

    for (genvar p = 1; p <= N_PORTS; p++) begin : g_codec

        e_link_state state;

        codec #(
            .RX_AW(RX_AW),
            .TX_AW(TX_AW)
        ) u_codec (

            .i_sys_clk(clk_sys),
            .i_tx_clk(clk_tx),
            .i_sys_rstn(sys_rstn),
            .i_tx_rstn(tx_rstn),

            .i_test_mode(i_test_mode),
            .i_test_clk(i_test_clk),

            .i_D(i_D[p]),
            .i_S(i_S[p]),
            .o_D(o_D[p]),
            .o_S(o_S[p]),

            // TX
            .i_tx_wr(tx_wr_en[p]),
            .i_tx_wdata(tx_data[p]),
            .o_tx_full(tx_full[p]),

            // RX
            .i_rx_rd(rx_rd_en[p]),
            .o_rx_rdata(rx_data[p]),
            .o_rx_valid(rx_valid[p]),

            // Time-code
            .i_tick(tc_send[p]),
            .i_timecode(tc_tx),
            .o_tick(tc_got[p]),
            .o_timecode(tc_rx[p]),

            // Controle de link
            .i_link_start(link_start[p]),
            .i_auto_start(link_autostart[p]),
            .i_link_disable(link_disable[p]),
            .i_run_div(link_run_div[p]),

            // Status
            .o_link_state(state),
            .o_link_run(link_run_codec[p]),
            .o_err_disconnect(link_err_disconnect[p]),
            .o_err_parity(link_err_parity[p]),
            .o_err_esc(link_err_esc[p]),
            .o_err_credit(link_err_credit[p]),
            .o_link_error(link_error[p])
        );

        assign rx_empty[p] = ~rx_valid[p];
        assign link_state[p] = state;

    end

endmodule