`timescale 1ns/1ps

module tb_sw_top;

    localparam int N_PORTS = 4;
    localparam int RX_AW   = 6;
    localparam int TX_AW   = 6;

    localparam logic [6:0] EXT_RUN_DIV = 7'h13;

    localparam int MONITOR_BUFFER_SIZE = 1024;
    localparam int CODEC_1_BUFFER_SIZE = 1024;

    int n_pass = 0;
    int n_fail = 0;

    logic clk_sys;
    logic clk_tx;

    logic rst_sys_n;
    logic rst_tx_n;


    // enum errors
    localparam logic [4:0] RMAP_ERR_NONE = 5'd0; // Nenhum erro
    localparam logic [4:0] RMAP_ERR_INVALID_HEADER_CRC = 5'd1;
    localparam logic [4:0] RMAP_ERR_UNSUPPORTED_PROTOCOL = 5'd2;
    localparam logic [4:0] RMAP_ERR_SRC_LOGICAL_ADDR = 5'd3;
    localparam logic [4:0] RMAP_ERR_SRC_PATH_SEQ = 5'd4;
    localparam logic [4:0] RMAP_ERR_UNUSED_CMD_PKT = 5'd5;
    localparam logic [4:0] RMAP_ERR_INVALID_DEST_KEY = 5'd6;
    localparam logic [4:0] RMAP_ERR_INVALID_DATA_CRC = 5'd7;
    localparam logic [4:0] RMAP_ERR_EARLY_EOP = 5'd8;
    localparam logic [4:0] RMAP_ERR_CARGO_TOO_LARGE = 5'd9;
    localparam logic [4:0] RMAP_ERR_EARLY_EEP = 5'd10;
    localparam logic [4:0] RMAP_ERR_VERIFY_BUFFER_OVERRUN = 5'd11;
    localparam logic [4:0] RMAP_ERR_CMD_NOT_IMPLEMENTED = 5'd12; 
    localparam logic [4:0] RMAP_ERR_INVALID_DATA_LENGH = 5'd13; 
    localparam logic [4:0] RMAP_ERR_INVALID_REGISTER_ADDRESS = 5'd14;
    localparam logic [4:0] RMAP_ERR_RMW_DATA_LENGH_ERROR = 5'd15;
    localparam logic [4:0] RMAP_ERR_INVALID_DESTINATION_LOGICAL_ADDRESS = 5'd16;

    // enum code errors
    localparam logic [7:0] RMAP_CODE_NONE = 8'h00;
    localparam logic [7:0] RMAP_CODE_NO_REPLY = 8'hFF;

    localparam logic [7:0] RMAP_CODE_UNUSED_CMD_PKT = 8'h02;
    localparam logic [7:0] RMAP_CODE_INVALID_DEST_KEY = 8'h03;
    localparam logic [7:0] RMAP_CODE_INVALID_DATA_CRC = 8'h04;
    localparam logic [7:0] RMAP_CODE_EARLY_EOP = 8'h05;
    localparam logic [7:0] RMAP_CODE_CARGO_TOO_LARGE = 8'h06;
    localparam logic [7:0] RMAP_CODE_EARLY_EEP = 8'h07;
    localparam logic [7:0] RMAP_CODE_VERIFY_BUFFER_OVERRUN = 8'h09;
    localparam logic [7:0] RMAP_CODE_CMD_NOT_IMPLEMENTED = 8'h0A;
    localparam logic [7:0] RMAP_CODE_INVALID_DATA_LENGH = 8'h0A;
    localparam logic [7:0] RMAP_CODE_INVALID_REGISTER_ADDRESS = 8'h0A;
    localparam logic [7:0] RMAP_CODE_RMW_DATA_LENGH_ERROR = 8'h0B;
    localparam logic [7:0] RMAP_CODE_INVALID_DESTINATION_LOGICAL_ADDRESS = 8'h0C;

    initial clk_sys = 1'b0;
    always #10 clk_sys = ~clk_sys;

    initial begin
        clk_tx = 1'b0;
        #1.3;
        forever #2.5 clk_tx = ~clk_tx;
    end

    // Sinais SpaceWire do DUT
    logic [N_PORTS:1] spw_d_i;
    logic [N_PORTS:1] spw_s_i;

    logic [N_PORTS:1] spw_d_o;
    logic [N_PORTS:1] spw_s_o;

    // Conexao fisica entre portas 2 e 3
    assign spw_d_i[2] = spw_d_o[3];
    assign spw_s_i[2] = spw_s_o[3];

    assign spw_d_i[3] = spw_d_o[2];
    assign spw_s_i[3] = spw_s_o[2];

    // Codec 1: externo conectado a porta 1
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

    logic [8:0] codec1_rx_buffer [0:CODEC_1_BUFFER_SIZE-1];
    int codec1_rx_count;

    // Transmissao do codec 1 para o DUT
    assign spw_d_i[1] = codec1_d_o;
    assign spw_s_i[1] = codec1_s_o;

    // Codec 2: monitor conectado a porta 4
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
    logic [8:0] monitor_rx_buffer [0:MONITOR_BUFFER_SIZE-1];

    int monitor_rx_count;

    // Controle dos links do DUT: registradores das portas (reset: LINK_START = AUTO_START = 1, RUN_DIV = 19)

    // Status interno do DUT (sem portas de saída: lido pelo RMAP)
    wire [N_PORTS:1]      link_error_o = dut.link_error;
    wire [N_PORTS:0]      err_route_o  = dut.err_route;
    wire [N_PORTS:1][2:0] link_state_o = dut.link_state;

    // Instancia do DUT
    sw_top #(
        .N_PORTS(N_PORTS),
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) dut (

        .clk_sys(clk_sys),
        .clk_tx(clk_tx),

        .rstn(rst_sys_n),   // reset único, sincronizado dentro do sw_top

        .i_D(spw_d_i),
        .i_S(spw_s_i),

        .o_D(spw_d_o),
        .o_S(spw_s_o),

        // DFT: functional mode
        .i_test_mode(1'b0),
        .i_test_clk(1'b0)
    );

    // Codec 1: transmissor externo da porta 1
    codec #(
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) u_codec_port1 (

        .i_sys_clk(clk_sys),
        .i_tx_clk(clk_tx),

        .i_sys_rstn(rst_sys_n),
        .i_tx_rstn(rst_tx_n),

        // DFT: functional mode
        .i_test_mode(1'b0),
        .i_test_clk(1'b0),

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

    // Codec 2: monitor da porta 4
    codec #(
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) u_monitor_codec (

        .i_sys_clk(clk_sys),
        .i_tx_clk(clk_tx),

        .i_sys_rstn(rst_sys_n),
        .i_tx_rstn(rst_tx_n),

        // DFT: functional mode
        .i_test_mode(1'b0),
        .i_test_clk(1'b0),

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

    // Tarefas auxiliares
    task tick(input int cycles = 1);
        repeat (cycles) begin
            @(posedge clk_sys);
            #1;
        end
    endtask

    task pass_fail(input string name, input logic ok, input string msg);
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
        ok = !$isunknown(link_error_o) && !$isunknown(err_route_o) && !$isunknown(link_state_o);
        pass_fail(name, ok,
            $sformatf("link_error=%b err_route=%b link_state=%h", link_error_o, err_route_o, link_state_o));
    endtask

    // Envio de palavras pela porta 1
    task send_port1_word(input logic [8:0] word);
        int timeout;
        timeout = 0;
        @(negedge clk_sys);   // alinha: chamado logo depois do posedge, o wr subia e descia sem borda
        while ((!codec1_link_run || codec1_tx_full) && timeout < 10000) begin
            @(negedge clk_sys);
            timeout++;
        end

        if (timeout >= 10000) begin
            $error("[FAIL] Porta 1: link indisponivel ou TX cheio");
        end else begin
            codec1_tx_wdata = word;
            codec1_tx_wr = 1'b1;
            @(negedge clk_sys);
            codec1_tx_wr = 1'b0;
        end

    endtask

    // Tarefas RMAP
    function automatic logic [7:0] calc_crc8(input logic [7:0] seed, input logic [7:0] data);
        logic [7:0] c;
        begin
            c = seed ^ data;
            for (integer j = 0;j < 8;j = j + 1) begin
                if (c[0])
                    c = (c >> 1) ^ 8'hE0;
                else
                    c = c >> 1;
            end
            return c;
        end
    endfunction
    

    logic [7:0] source_path_base;
    logic [7:0] source_path_base_reply; 
    task automatic send_header(
        input  logic [7:0] instruction,
        input  logic [15:0] transaction_id,
        input  logic [31:0] address,
        input  logic [23:0] data_length,
        output logic [7:0] header_crc,
        input logic [7:0]  destination_key, // Corrigido de 'estination_key'
        input logic [4:0] type_erro
    );
        logic [7:0] b;
        begin
            @(negedge clk_sys);
            header_crc = 8'h00;
            b = 8'h00; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            
            if (type_erro == RMAP_ERR_INVALID_DESTINATION_LOGICAL_ADDRESS) begin
                b = 8'hFF; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            end else begin
                b = 8'hFE; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            end
            
            b = 8'h01; 
            if (type_erro == RMAP_ERR_UNSUPPORTED_PROTOCOL) b = 8'hFF; // Injeta erro
            send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            
            b = instruction; 
            if (type_erro == RMAP_ERR_UNUSED_CMD_PKT) b = 8'h3D; // Injeta erro (Packet Type/Command inválido)
            send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            
            b = destination_key; 
            if (type_erro == RMAP_ERR_INVALID_DEST_KEY) b = ~destination_key; // Injeta erro (Key invertida)
            send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            
            // TODO não está parametrizado para construir caminho, está fixo apenas para a porta 1
            b = 8'h00; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = 8'h00; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = 8'h00; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = 8'h01; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);

            b = 8'h20; // TODO prestar atenção nisso, pq isso muda  o roteamento 
            if (type_erro == RMAP_ERR_SRC_LOGICAL_ADDR) b = 8'h1F; // Injeta erro (Valor fora do range 20h-FFh)
            send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);

            b = transaction_id[15:8];
            send_port1_word({1'b0, b});
            header_crc = calc_crc8(header_crc, b);

            b = transaction_id[7:0];
            send_port1_word({1'b0, b});
            header_crc = calc_crc8(header_crc, b);

            b = 8'h00; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);// Extended address

            b = address[31:24]; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = address[23:16]; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = address[15:8]; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);
            b = address[7:0]; send_port1_word({1'b0, b}); header_crc = calc_crc8(header_crc, b);

            b = data_length[23:16];
            send_port1_word({1'b0, b});
            header_crc = calc_crc8(header_crc, b);

            b = data_length[15:8];
            send_port1_word({1'b0, b});
            header_crc = calc_crc8(header_crc, b);

            b = data_length[7:0];
            if (type_erro == RMAP_ERR_INVALID_DATA_LENGH) b = b + 8'h01;
            send_port1_word({1'b0, b});
            header_crc = calc_crc8(header_crc, b);

            b = header_crc;
            if (type_erro == RMAP_ERR_INVALID_HEADER_CRC) b = ~header_crc; // Injeta erro (CRC invertido)
            send_port1_word({1'b0, b});

            if (type_erro == RMAP_ERR_EARLY_EOP) send_port1_word(spw_pkg::CONST_EOP);
            if (type_erro == RMAP_ERR_EARLY_EEP) send_port1_word(spw_pkg::CONST_EEP); // EEP logo depois do CRC do cabeçalho
            
        end
    endtask

    task automatic test_write_reg(input logic [31:0] address, input logic [31:0] value, input logic [15:0] transaction_id, logic [7:0] expected_status, input logic [7:0] destination_key, input logic [4:0] type_erro);
        logic [7:0] header_crc;
        logic [7:0] data_crc;
        logic [7:0] b;
        logic [7:0] command_write;
        begin

            // o 01 ao final é para colocar que o caminho até o roteador tem até 4 saltos, mas 
            // os 3 primeiros serão zero
            command_write = 8'b01_1110_01;

            send_header(command_write, transaction_id, address, 24'd4, header_crc, destination_key, type_erro);

            data_crc = 8'h00;
            b = value[31:24]; send_port1_word({1'b0, b});data_crc = calc_crc8(data_crc, b);
            b = value[23:16]; send_port1_word({1'b0, b});data_crc = calc_crc8(data_crc, b);
            b = value[15:8]; send_port1_word({1'b0, b});data_crc = calc_crc8(data_crc, b);
            b = value[7:0]; send_port1_word({1'b0, b});data_crc = calc_crc8(data_crc, b);
            
            // Injeção do erro de Data CRC
            b = data_crc;
            if (type_erro == RMAP_ERR_INVALID_DATA_CRC) begin
                b = ~data_crc; // Inverte o CRC calculado para forçar a falha no DUT
            end
            send_port1_word({1'b0, b});
            send_port1_word(spw_pkg::CONST_EOP);
            
        end
    endtask


    // READ INCREMENTING sem dados no comando: cabeçalho + EOP
    task automatic test_read_inc(input logic [31:0] address, input logic [23:0] length, input logic [15:0] transaction_id);
        logic [7:0] header_crc;
        begin
            // 01 = comando, 0011 = read incrementing, 01 = caminho de resposta com até 4 bytes
            send_header(8'b01_0011_01, transaction_id, address, length, header_crc, 8'hAA, RMAP_ERR_NONE);
            send_port1_word(spw_pkg::CONST_EOP);
        end
    endtask

    // READ SINGLE de uma palavra: resposta pelo lógico 32 no codec 1, dado nos bytes 12--15
    task automatic read_word(input logic [31:0] address, input logic [15:0] transaction_id,
                             output logic [31:0] data, output logic ok);
        logic [7:0] header_crc;
        int base;
        begin
            base = codec1_rx_count;
            // 01 = comando, 0010 = read single, 01 = caminho de resposta com até 4 bytes
            send_header(8'b01_0010_01, transaction_id, address, 24'd4, header_crc, 8'hAA, RMAP_ERR_NONE);
            send_port1_word(spw_pkg::CONST_EOP);
            for (int t = 0; t < 5000 && codec1_rx_count < base + 18; t++) tick();
            ok   = codec1_rx_count == base + 18 && codec1_rx_buffer[base + 3] == 9'h000 &&
                   codec1_rx_buffer[base + 17] == spw_pkg::CONST_EOP;
            data = {codec1_rx_buffer[base + 12][7:0], codec1_rx_buffer[base + 13][7:0],
                    codec1_rx_buffer[base + 14][7:0], codec1_rx_buffer[base + 15][7:0]};
        end
    endtask

    // Monitor RX do codec da porta 1, basicamente as respostas da porta zero ao comandos
    initial forever begin
        @(negedge clk_sys);
        codec1_rx_rd = 1'b0;
        if (rst_sys_n && codec1_rx_valid) begin
            if (codec1_rx_count < CODEC_1_BUFFER_SIZE) begin
                codec1_rx_buffer[codec1_rx_count] = codec1_rx_data;
                $display("[RX CODEC 1] Buffer[%0d] = %03h", codec1_rx_count, codec1_rx_data);
                codec1_rx_count++;
            end else begin
                $error("[RX CODEC 1] Buffer cheio!");
            end
            codec1_rx_rd = 1'b1; // Solicita leitura da FIFO RX

        end

    end

    // Monitor RX do codec conectado a porta 4, basicamente o nosso teste de envio de dados que entra pela porta 1
    initial forever begin
        @(negedge clk_sys);
        monitor_rx_rd = 1'b0;
        if (rst_sys_n && monitor_rx_valid) begin
            if (monitor_rx_count < MONITOR_BUFFER_SIZE) begin
                monitor_rx_buffer[monitor_rx_count] = monitor_rx_data;
                $display("[RX MONITOR PORTA 4] Buffer[%0d] = %03h", monitor_rx_count, monitor_rx_data);
                monitor_rx_count++;
            end else begin
                $error("[RX MONITOR PORTA 4] Buffer cheio!");
            end
            monitor_rx_rd = 1'b1; // Solicita leitura da FIFO RX
        end
    end


    // Exibicao do buffer da porta 1
    task print_codec_1_buffer;

        $display("");
        $display("============================================");
        $display(" BUFFER RX DO CODEC MONITOR - PORTA 1");
        $display("============================================");

        $display(
            "Total de palavras armazenadas: %0d",
            codec1_rx_count
        );

        for (int i = 0; i < codec1_rx_count; i++) begin
            $display("BUFFER[%0d] = %03h", i, codec1_rx_buffer[i]);
        end

        $display("============================================");
        $display("");

    endtask

    // Exibicao do buffer da porta 4, por onde sai os dados desse teste
    task print_monitor_buffer;

        $display("");
        $display("============================================");
        $display(" BUFFER RX DO CODEC MONITOR - PORTA 4");
        $display("============================================");

        $display("Total de palavras armazenadas: %0d", monitor_rx_count);

        for (int i = 0; i < monitor_rx_count; i++) begin
            $display("BUFFER[%0d] = %03h", i, monitor_rx_buffer[i]);
        end

        $display("============================================");
        $display("");

    endtask


    logic [7:0] destination_key;
    logic [7:0] status;
    logic [4:0] type_erro;
    int         rx_before;
    logic [4:0] err_route_seen = '0;   // OR de err_route_o
    always @(posedge clk_sys) err_route_seen <= err_route_seen | err_route_o;


    initial begin

        $dumpfile("waves/tb_spw_top.vcd");
        $dumpvars(0, tb_sw_top);

        // Inicializacao
        rst_sys_n = 1'b0;
        rst_tx_n  = 1'b0;

        // Codec 1 - porta 1
        codec1_link_start   = 1'b0;
        codec1_auto_start   = 1'b0;
        codec1_link_disable = 1'b0;

        codec1_tx_wr    = 1'b0;
        codec1_tx_wdata = '0;

        codec1_rx_count = 0;

        // Codec monitor - porta 4
        monitor_link_start   = 1'b0;
        monitor_auto_start   = 1'b0;
        monitor_link_disable = 1'b0;

        monitor_rx_rd    = 1'b0;
        monitor_rx_count = 0;

        tick(10);

        rst_sys_n = 1'b1;
        rst_tx_n  = 1'b1;

        // Inicializacao dos links
        codec1_link_start  = 1'b1;
        monitor_link_start = 1'b1;

        // Aguarda inicializacao do codec 1
        begin
            repeat (5000) begin
                if (codec1_link_run === 1'b1)
                    break;
                @(posedge clk_sys);
            end

            pass_fail("Link externo da porta 1", codec1_link_run === 1'b1,
                $sformatf("codec1_link_run=%b", codec1_link_run)
            );
        end

        // Aguarda inicializacao do codec monitor
        begin
            repeat (5000) begin
                if (monitor_link_run === 1'b1)
                    break;
                @(posedge clk_sys);
            end

            pass_fail("Link monitor da porta 4", monitor_link_run === 1'b1,
                $sformatf("monitor_link_run=%b", monitor_link_run));
        end

        @(posedge clk_sys);

        codec1_link_start  = 1'b0;
        monitor_link_start = 1'b0;

        // Injecao de dados pela porta 1
        $display("--------------------------------------------");
        $display("INJECAO DE DADOS PELA PORTA 1");
        $display("--------------------------------------------");

        send_port1_word(9'h002); // rotea pela porta 02
        send_port1_word(9'h004); // rotea pela porta 04
        send_port1_word(9'h000);
        send_port1_word(9'h001);
        send_port1_word(9'h002);
        send_port1_word(9'h003);
        send_port1_word(9'h004);
        send_port1_word(9'h005);
        send_port1_word(spw_pkg::CONST_EOP);

        for (int t = 0; t < 5000 && monitor_rx_count < 7; t++) tick();
        tick(500);   // nada além do pacote

        pass_fail("Caminho 2 -> laço 2/3 -> caminho 4",
            monitor_rx_count == 7 && monitor_rx_buffer[0] == 9'h000 &&
            monitor_rx_buffer[5] == 9'h005 && monitor_rx_buffer[6] == spw_pkg::CONST_EOP,
            $sformatf("%0d palavras no monitor", monitor_rx_count));

        // Tabela de rotas: lógico 32 (o iniciador, palavra 0x020, byte 0x080) para a porta 1,
        // para a resposta do RMAP voltar ao codec 1
        type_erro       = RMAP_ERR_NONE;
        destination_key = 8'hAA;
        status          = 8'h00;

        rx_before = codec1_rx_count;
        test_write_reg(32'h00000080, 32'h00000001, 16'h0001, status, destination_key, type_erro);

        tick(5000);

        // resposta de escrita: 020 001 039 status 0fe tid tid crc EOP (cabeçalho lógico mantido)
        pass_fail("Resposta do RMAP pelo lógico 32 para a porta 1",
            codec1_rx_count == rx_before + 9 &&
            codec1_rx_buffer[rx_before]     == 9'h020 &&
            codec1_rx_buffer[rx_before + 3] == 9'h000 &&
            codec1_rx_buffer[rx_before + 8] == spw_pkg::CONST_EOP,
            $sformatf("%0d palavras novas no codec 1", codec1_rx_count - rx_before));

        // Lógico 40 (palavra 0x028, byte 0x0A0) para a porta 4
        test_write_reg(32'h000000A0, 32'h00000004, 16'h0002, status, destination_key, type_erro);

        tick(5000);

        // Lógico 40: cabeçalho mantido, sai pela porta 4
        rx_before = monitor_rx_count;
        send_port1_word(9'h028);
        send_port1_word(9'h0C1);
        send_port1_word(9'h0C2);
        send_port1_word(spw_pkg::CONST_EOP);

        tick(500);

        pass_fail("Lógico 40 para a porta 4",
            monitor_rx_count == rx_before + 4 &&
            monitor_rx_buffer[rx_before]     == 9'h028 &&
            monitor_rx_buffer[rx_before + 1] == 9'h0C1 &&
            monitor_rx_buffer[rx_before + 2] == 9'h0C2 &&
            monitor_rx_buffer[rx_before + 3] == spw_pkg::CONST_EOP,
            $sformatf("%0d palavras novas no monitor", monitor_rx_count - rx_before));

        // Lógico 33 sem rota (tabela zerada pela varredura de reset do RMAP): descartado
        rx_before = monitor_rx_count;
        send_port1_word(9'h021);
        send_port1_word(9'h0D1);
        send_port1_word(spw_pkg::CONST_EOP);

        tick(500);

        pass_fail("Lógico 33 sem rota é descartado", monitor_rx_count == rx_before,
            $sformatf("%0d palavras novas no monitor", monitor_rx_count - rx_before));

        // Leitura longa seguida de escrita: a resposta da leitura (526 palavras) passa das fifos
        // de TX da porta 0 (16) e da porta 1 (64) e segura o RMAP enquanto o comando de escrita
        // chega e enche a fifo de RX da porta 0. O comando tem que esperar, não ser descartado.
        rx_before = codec1_rx_count;
        err_route_seen = '0;
        test_read_inc(32'h00000080, 24'd512, 16'h0010);    // 128 palavras (0x020--0x09F)
        test_write_reg(32'h00000084, 32'h00000002, 16'h0011, status, destination_key, type_erro);

        for (int t = 0; t < 60000 && codec1_rx_count < rx_before + 535; t++) tick();
        tick(500);

        // leitura: 12 de cabeçalho + 512 de dados + CRC + EOP = 526; escrita: 9
        pass_fail("Leitura de 128 palavras + escrita: duas respostas",
            codec1_rx_count == rx_before + 535 &&
            codec1_rx_buffer[rx_before + 3]   == 9'h000 &&         // status da leitura
            codec1_rx_buffer[rx_before + 525] == spw_pkg::CONST_EOP &&
            codec1_rx_buffer[rx_before + 529] == 9'h000 &&         // status da escrita
            codec1_rx_buffer[rx_before + 534] == spw_pkg::CONST_EOP &&
            err_route_seen == '0,
            $sformatf("%0d palavras novas no codec 1 (esperado 535), erro de rota=%b",
                      codec1_rx_count - rx_before, err_route_seen));

        // RUN_DIV não muda com o link em Run (o valor cruza para clk_tx sem sincronizar)
        begin
            logic [31:0] w;
            logic        rd_ok;

            // porta 4 em Run: escreve RUN_DIV = 9 (start, auto), tem que ficar 19
            test_write_reg(32'h00000010, 32'h00000096, 16'h0020, status, destination_key, type_erro);
            tick(2000);
            read_word(32'h00000010, 16'h0021, w, rd_ok);
            pass_fail("RUN_DIV ignorado em Run", rd_ok && w[10:4] == 7'd19 && w[18:16] == 3'd5,
                $sformatf("ok=%b palavra=%08h (RUN_DIV=%0d, estado=%0d)", rd_ok, w, w[10:4], w[18:16]));

            // LINK_DISABLE e depois RUN_DIV = 9 com o link fora de Run: aceito
            test_write_reg(32'h00000010, 32'h00000137, 16'h0022, status, destination_key, type_erro);
            tick(2000);
            test_write_reg(32'h00000010, 32'h00000097, 16'h0023, status, destination_key, type_erro);
            tick(2000);
            read_word(32'h00000010, 16'h0024, w, rd_ok);
            pass_fail("RUN_DIV aceito fora de Run", rd_ok && w[15:0] == 16'h0097 && w[18:16] != 3'd5,
                $sformatf("ok=%b palavra=%08h (RUN_DIV=%0d, estado=%0d)", rd_ok, w, w[10:4], w[18:16]));

            // volta para 10 Mb/s e religa: o monitor responde com auto_start (passa por
            // Started ao receber o NULL do roteador, [SpW] 5.5.7.4 b.7)
            monitor_auto_start = 1'b1;
            test_write_reg(32'h00000010, 32'h00000136, 16'h0025, status, destination_key, type_erro);
            for (int t = 0; t < 5000 && monitor_link_run !== 1'b1; t++) tick();
            pass_fail("Porta 4 volta a Run", monitor_link_run === 1'b1,
                $sformatf("monitor_link_run=%b", monitor_link_run));
        end

        // TIME_CODE_ENABLE (0x107, byte 0x41C): reset 1 (a varredura de reset do RMAP não pode
        // zerar), escrita chega no sw_tc_unit
        begin
            logic [31:0] w;
            logic        rd_ok;

            read_word(32'h0000041C, 16'h0030, w, rd_ok);
            pass_fail("TC_EN = 1 depois do reset", rd_ok && w == 32'h1 && dut.u_tc.tc_en_i === 1'b1,
                $sformatf("ok=%b palavra=%08h tc_en_i=%b", rd_ok, w, dut.u_tc.tc_en_i));

            test_write_reg(32'h0000041C, 32'h00000000, 16'h0031, status, destination_key, type_erro);
            tick(2000);
            read_word(32'h0000041C, 16'h0032, w, rd_ok);
            pass_fail("TC_EN = 0 escrito", rd_ok && w == 32'h0 && dut.u_tc.tc_en_i === 1'b0,
                $sformatf("ok=%b palavra=%08h tc_en_i=%b", rd_ok, w, dut.u_tc.tc_en_i));

            test_write_reg(32'h0000041C, 32'h00000001, 16'h0033, status, destination_key, type_erro);
            tick(2000);
            pass_fail("TC_EN = 1 de novo", dut.u_tc.tc_en_i === 1'b1,
                $sformatf("tc_en_i=%b", dut.u_tc.tc_en_i));
        end

        // Exibicao dos buffers recebidos
        print_monitor_buffer();
        print_codec_1_buffer();

        // Resumo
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

        if (n_fail == 0)
            $display("*** PASS ***");
        else
            $display("*** FAIL (%0d erros totais) ***", n_fail);

        $finish;

    end

    // Timeout global
    initial begin
        #5000000;
        $fatal(1, "Timeout global da simulacao");
    end

endmodule
