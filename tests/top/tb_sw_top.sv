`timescale 1ns/1ps

module tb_sw_top;

    localparam int N_PORTS = 4;
    localparam int RX_AW   = 6;
    localparam int TX_AW   = 6;

    localparam logic [6:0] EXT_RUN_DIV = 7'h13;

    localparam int MONITOR_BUFFER_SIZE = 1024;

    int n_pass = 0;
    int n_fail = 0;

    logic clk_sys;
    logic clk_tx;

    logic rst_sys_n;
    logic rst_tx_n;

    initial clk_sys = 1'b0;
    always #10 clk_sys = ~clk_sys;

    initial begin
        clk_tx = 1'b0;
        #1.3;
        forever #2.5 clk_tx = ~clk_tx;
    end

    // ====================================================
    // Sinais SpaceWire do DUT
    // ====================================================

    logic [N_PORTS:1] spw_d_i;
    logic [N_PORTS:1] spw_s_i;

    logic [N_PORTS:1] spw_d_o;
    logic [N_PORTS:1] spw_s_o;

    // ====================================================
    // Conexao fisica entre portas 2 e 3
    // ====================================================

    assign spw_d_i[2] = spw_d_o[3];
    assign spw_s_i[2] = spw_s_o[3];

    assign spw_d_i[3] = spw_d_o[2];
    assign spw_s_i[3] = spw_s_o[2];

    // ====================================================
    // Codec 1: externo conectado a porta 1
    // ====================================================

    logic codec1_d_o;
    logic codec1_s_o;

    logic codec1_link_start;
    logic codec1_auto_start;
    logic codec1_link_disable;

    logic codec1_tx_wr;
    logic [8:0] codec1_tx_wdata;
    logic codec1_tx_full;

    logic codec1_rx_rd;
    logic [8:0] codec1_rx_data;
    logic codec1_rx_valid;

    logic codec1_link_run;

    // Transmissao do codec 1 para o DUT
    assign spw_d_i[1] = codec1_d_o;
    assign spw_s_i[1] = codec1_s_o;

    // ====================================================
    // Codec 2: monitor conectado a porta 4
    // ====================================================

    logic monitor_d_o;
    logic monitor_s_o;

    logic monitor_link_start;
    logic monitor_auto_start;
    logic monitor_link_disable;

    logic monitor_rx_rd;
    logic [8:0] monitor_rx_data;
    logic monitor_rx_valid;

    logic monitor_link_run;

    // Transmissao do monitor para o DUT
    // Neste testbench o TX do monitor nao sera utilizado.
    assign spw_d_i[4] = monitor_d_o;
    assign spw_s_i[4] = monitor_s_o;

    // ====================================================
    // Buffer de armazenamento do RX da porta 4
    // ====================================================

    logic [8:0] monitor_rx_buffer [0:MONITOR_BUFFER_SIZE-1];

    int monitor_rx_count;

    // ====================================================
    // Controle dos links do DUT
    // ====================================================

    logic [N_PORTS:1] link_start_i;
    logic [N_PORTS:1] auto_start_i;
    logic [N_PORTS:1] link_disable_i;
    logic [N_PORTS:1] run_div_i;

    logic tc_en_i;

    // ====================================================
    // Status do DUT
    // ====================================================

    logic [N_PORTS:1] link_error_o;
    logic [N_PORTS:0] err_route_o;
    logic [N_PORTS:1][2:0] link_state_o;

    // ====================================================
    // Instancia do DUT
    // ====================================================

    sw_top #(
        .N_PORTS(N_PORTS),
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) dut (

        .clk_sys(clk_sys),
        .clk_tx(clk_tx),

        .rst_sys_n(rst_sys_n),
        .rst_tx_n(rst_tx_n),

        .spw_d_i(spw_d_i),
        .spw_s_i(spw_s_i),

        .spw_d_o(spw_d_o),
        .spw_s_o(spw_s_o),

        .link_start_i(link_start_i),
        .auto_start_i(auto_start_i),
        .link_disable_i(link_disable_i),
        .run_div_i(run_div_i),

        .tc_en_i(tc_en_i),

        .link_error_o(link_error_o),
        .err_route_o(err_route_o),
        .link_state_o(link_state_o)
    );

    // ====================================================
    // Codec 1: transmissor externo da porta 1
    // ====================================================

    codec #(
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) u_codec_port1 (

        .i_sys_clk(clk_sys),
        .i_tx_clk(clk_tx),

        .i_sys_rstn(rst_sys_n),
        .i_tx_rstn(rst_tx_n),

        // RX: DUT porta 1 -> codec externo
        .i_D(spw_d_o[1]),
        .i_S(spw_s_o[1]),

        // TX: codec externo -> DUT porta 1
        .o_D(codec1_d_o),
        .o_S(codec1_s_o),

        // TX
        .i_tx_wr(codec1_tx_wr),
        .i_tx_wdata(codec1_tx_wdata),
        .o_tx_full(codec1_tx_full),

        // RX
        .i_rx_rd(codec1_rx_rd),
        .o_rx_rdata(codec1_rx_data),
        .o_rx_valid(codec1_rx_valid),

        // Time-code
        .i_tick(1'b0),
        .i_timecode(8'h00),
        .o_tick(),
        .o_timecode(),

        // Controle do link
        .i_link_start(codec1_link_start),
        .i_auto_start(codec1_auto_start),
        .i_link_disable(codec1_link_disable),
        .i_run_div(EXT_RUN_DIV),

        // Status
        .o_link_state(),
        .o_link_run(codec1_link_run),
        .o_link_error()
    );

    // ====================================================
    // Codec 2: monitor da porta 4
    // ====================================================

    codec #(
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) u_monitor_codec (

        .i_sys_clk(clk_sys),
        .i_tx_clk(clk_tx),

        .i_sys_rstn(rst_sys_n),
        .i_tx_rstn(rst_tx_n),

        // RX: DUT porta 4 -> codec monitor
        .i_D(spw_d_o[4]),
        .i_S(spw_s_o[4]),

        // TX: codec monitor -> DUT porta 4
        .o_D(monitor_d_o),
        .o_S(monitor_s_o),

        // TX desabilitado
        .i_tx_wr(1'b0),
        .i_tx_wdata(9'h000),
        .o_tx_full(),

        // RX
        .i_rx_rd(monitor_rx_rd),
        .o_rx_rdata(monitor_rx_data),
        .o_rx_valid(monitor_rx_valid),

        // Time-code
        .i_tick(1'b0),
        .i_timecode(8'h00),
        .o_tick(),
        .o_timecode(),

        // Controle do link
        .i_link_start(monitor_link_start),
        .i_auto_start(monitor_auto_start),
        .i_link_disable(monitor_link_disable),
        .i_run_div(EXT_RUN_DIV),

        // Status
        .o_link_state(),
        .o_link_run(monitor_link_run),
        .o_link_error()
    );

    // ====================================================
    // Tarefas auxiliares
    // ====================================================

    task tick(input int cycles = 1);
        repeat (cycles) begin
            @(posedge clk_sys);
            #1;
        end
    endtask

    task pass_fail(
        input string name,
        input logic ok,
        input string msg
    );

        if (ok) begin
            $display("[PASS] %s: %s", name, msg);
            n_pass++;
        end else begin
            $error("[FAIL] %s: %s", name, msg);
            n_fail++;
        end

    endtask

    task check_known_status(input string name);

        logic ok;

        ok = !$isunknown(link_error_o) &&
             !$isunknown(err_route_o) &&
             !$isunknown(link_state_o);

        pass_fail(
            name,
            ok,
            $sformatf(
                "link_error=%b err_route=%b link_state=%h",
                link_error_o,
                err_route_o,
                link_state_o
            )
        );

    endtask

    // ====================================================
    // Envio de palavras pela porta 1
    // ====================================================

    task send_port1_word(input logic [8:0] word);

        int timeout;

        timeout = 0;

        while ((!codec1_link_run || codec1_tx_full) &&
               timeout < 10000) begin

            @(negedge clk_sys);
            timeout++;

        end

        if (timeout >= 10000) begin

            $error(
                "[FAIL] Porta 1: link indisponivel ou TX cheio"
            );

        end else begin

            codec1_tx_wdata = word;
            codec1_tx_wr = 1'b1;

            @(negedge clk_sys);

            codec1_tx_wr = 1'b0;

        end

    endtask

    // ====================================================
    // Monitor RX do codec da porta 1
    // ====================================================

    initial forever begin

        @(negedge clk_sys);

        codec1_rx_rd = 1'b0;

        if (rst_sys_n && codec1_rx_valid) begin

            $display(
                "[RX CODEC 1] Porta 1 recebeu: %03h",
                codec1_rx_data
            );

            codec1_rx_rd = 1'b1;

        end

    end

    // ====================================================
    // Monitor RX do codec conectado a porta 4
    // ====================================================

    initial forever begin

        @(negedge clk_sys);

        monitor_rx_rd = 1'b0;

        if (rst_sys_n && monitor_rx_valid) begin

            if (monitor_rx_count < MONITOR_BUFFER_SIZE) begin

                // Armazena a palavra recebida
                monitor_rx_buffer[monitor_rx_count] =
                    monitor_rx_data;

                $display(
                    "[RX MONITOR PORTA 4] Buffer[%0d] = %03h",
                    monitor_rx_count,
                    monitor_rx_data
                );

                monitor_rx_count++;

            end else begin

                $error(
                    "[RX MONITOR PORTA 4] Buffer cheio!"
                );

            end

            // Solicita leitura da FIFO RX
            monitor_rx_rd = 1'b1;

        end

    end

    // ====================================================
    // Monitoramento de status do DUT
    // ====================================================

    int mon_cycles;
    int mon_unknown;

    initial begin
        mon_cycles = 0;
        mon_unknown = 0;
    end

    initial forever begin

        @(negedge clk_sys);

        if (rst_sys_n && rst_tx_n) begin

            if ($isunknown(link_error_o) ||
                $isunknown(err_route_o) ||
                $isunknown(link_state_o)) begin

                mon_unknown++;

            end

            mon_cycles++;

        end

    end

    // ====================================================
    // Exibicao do buffer da porta 4
    // ====================================================

    task print_monitor_buffer;

        $display("");
        $display("============================================");
        $display(" BUFFER RX DO CODEC MONITOR - PORTA 4");
        $display("============================================");

        $display(
            "Total de palavras armazenadas: %0d",
            monitor_rx_count
        );

        for (int i = 0; i < monitor_rx_count; i++) begin

            $display(
                "BUFFER[%0d] = %03h",
                i,
                monitor_rx_buffer[i]
            );

        end

        $display("============================================");
        $display("");

    endtask

    // ====================================================
    // Inicializacao e simulacao
    // ====================================================

    initial begin

        $dumpfile("waves/tb_spw_top.vcd");
        $dumpvars(0, tb_sw_top);

        // ------------------------------------------------
        // Inicializacao
        // ------------------------------------------------

        rst_sys_n = 1'b0;
        rst_tx_n  = 1'b0;

        link_start_i   = '0;
        auto_start_i   = '0;
        link_disable_i = '0;

        tc_en_i = 1'b0;

        // Codec 1 - porta 1
        codec1_link_start   = 1'b0;
        codec1_auto_start   = 1'b0;
        codec1_link_disable = 1'b0;

        codec1_tx_wr    = 1'b0;
        codec1_tx_wdata = '0;
        codec1_rx_rd    = 1'b0;

        // Codec monitor - porta 4
        monitor_link_start   = 1'b0;
        monitor_auto_start   = 1'b0;
        monitor_link_disable = 1'b0;

        monitor_rx_rd    = 1'b0;
        monitor_rx_count = 0;

        tick(10);

        rst_sys_n = 1'b1;
        rst_tx_n  = 1'b1;

        // ------------------------------------------------
        // Inicializacao dos links
        // ------------------------------------------------

        codec1_link_start = 1'b1;
        monitor_link_start = 1'b1;

        link_start_i[1] = 1'b1;
        link_start_i[2] = 1'b1;
        link_start_i[3] = 1'b1;
        link_start_i[4] = 1'b1;

        // ------------------------------------------------
        // Aguarda inicializacao do codec 1
        // ------------------------------------------------

        begin

            repeat (5000) begin

                if (codec1_link_run === 1'b1)
                    break;

                @(posedge clk_sys);

            end

            pass_fail(
                "Link externo da porta 1",
                codec1_link_run === 1'b1,
                $sformatf(
                    "codec1_link_run=%b",
                    codec1_link_run
                )
            );

        end

        // ------------------------------------------------
        // Aguarda inicializacao do codec monitor
        // ------------------------------------------------

        begin

            repeat (5000) begin

                if (monitor_link_run === 1'b1)
                    break;

                @(posedge clk_sys);

            end

            pass_fail(
                "Link monitor da porta 4",
                monitor_link_run === 1'b1,
                $sformatf(
                    "monitor_link_run=%b",
                    monitor_link_run
                )
            );

        end

        @(posedge clk_sys);

        codec1_link_start = 1'b0;
        monitor_link_start = 1'b0;

        // ------------------------------------------------
        // Injecao de dados pela porta 1
        // ------------------------------------------------

        $display("--------------------------------------------");
        $display("INJECAO DE DADOS PELA PORTA 1");
        $display("--------------------------------------------");

        send_port1_word(9'h002);
        send_port1_word(9'h004);
        send_port1_word(9'h000);
        send_port1_word(9'h001);
        send_port1_word(9'h002);
        send_port1_word(9'h003);
        send_port1_word(9'h004);
        send_port1_word(9'h005);
        send_port1_word(spw_pkg::CONST_EOP);

        // Aguarda processamento e recebimento na porta 4
        tick(500);

        // ------------------------------------------------
        // Exibe buffer recebido pela porta 4
        // ------------------------------------------------

        print_monitor_buffer();

        // ------------------------------------------------
        // Resumo
        // ------------------------------------------------

        $display("--------------------------------------------");

        $display(
            "RESUMO: %0d PASS, %0d FAIL",
            n_pass,
            n_fail
        );

        $display(
            "Palavras recebidas pelo monitor da porta 4: %0d",
            monitor_rx_count
        );

        $display(
            "Ciclos monitorados: %0d",
            mon_cycles
        );

        $display(
            "Ciclos com status desconhecido: %0d",
            mon_unknown
        );

        if (n_fail == 0)
            $display("*** PASS ***");
        else
            $display("*** FAIL (%0d erros totais) ***", n_fail);

        $finish;

    end

    // ====================================================
    // Timeout global
    // ====================================================

    initial begin

        #5000000;

        $fatal(
            1,
            "Timeout global da simulacao"
        );

    end

endmodule
