`timescale 1ns/1ps

// inicialização do link entre dois codecs ([SpW] 5.5.7)
//   - link_start de um lado e auto_start do outro: o lado auto_start passa por
//     Started e tem que mandar um NULL antes do primeiro FCT (5.5.7.5 b.6)
//   - LINK_DISABLE em Started/Connecting vai para ErrorReset e fica lá (5.5.7.2 c.1)
module tb_codec_link;

    import spw_pkg::*;

    int n_pass = 0;
    int n_fail = 0;

    logic clk_sys, clk_tx, rst_n;
    initial clk_sys = 0;
    initial clk_tx  = 0;
    always #10  clk_sys = ~clk_sys;   // 50 MHz
    always #2.5 clk_tx  = ~clk_tx;    // 200 MHz, mesma fase

    // linhas A <-> B
    logic d_ab, s_ab, d_ba, s_ba;

    // controle e status de cada codec (índice 0 = A, 1 = B)
    logic [1:0]       start, auto, dis;
    logic [1:0]       tx_wr, rx_rd;
    logic [1:0][8:0]  tx_wdata;
    logic [1:0][8:0]  rx_rdata;
    logic [1:0]       tx_full, rx_valid, run, err;
    e_link_state      st [2];

    codec u_a (
        .i_sys_clk(clk_sys), .i_tx_clk(clk_tx), .i_sys_rstn(rst_n), .i_tx_rstn(rst_n),
        .i_test_mode(1'b0), .i_test_clk(1'b0),
        .i_D(d_ba), .i_S(s_ba), .o_D(d_ab), .o_S(s_ab),
        .i_tx_wr(tx_wr[0]), .i_tx_wdata(tx_wdata[0]), .o_tx_full(tx_full[0]),
        .i_rx_rd(rx_rd[0]), .o_rx_rdata(rx_rdata[0]), .o_rx_valid(rx_valid[0]),
        .i_tick(1'b0), .i_timecode(8'h00), .o_tick(), .o_timecode(),
        .i_link_start(start[0]), .i_auto_start(auto[0]), .i_link_disable(dis[0]),
        .i_run_div(7'd19),
        .o_link_state(st[0]), .o_link_run(run[0]), .o_link_error(err[0])
    );

    codec u_b (
        .i_sys_clk(clk_sys), .i_tx_clk(clk_tx), .i_sys_rstn(rst_n), .i_tx_rstn(rst_n),
        .i_test_mode(1'b0), .i_test_clk(1'b0),
        .i_D(d_ab), .i_S(s_ab), .o_D(d_ba), .o_S(s_ba),
        .i_tx_wr(tx_wr[1]), .i_tx_wdata(tx_wdata[1]), .o_tx_full(tx_full[1]),
        .i_rx_rd(rx_rd[1]), .o_rx_rdata(rx_rdata[1]), .o_rx_valid(rx_valid[1]),
        .i_tick(1'b0), .i_timecode(8'h00), .o_tick(), .o_timecode(),
        .i_link_start(start[1]), .i_auto_start(auto[1]), .i_link_disable(dis[1]),
        .i_run_div(7'd19),
        .o_link_state(st[1]), .o_link_run(run[1]), .o_link_error(err[1])
    );

    // sondas: primeira escrita aceita na fifo de TX de cada link-up e o sent_null na
    // passagem Started -> Connecting
    logic [1:0]       wr_acc;
    logic [1:0][2:0]  wr_type;
    logic [1:0]       sent_null;
    assign wr_acc[0]    = u_a.u_tx.sys_wr_valid && u_a.u_tx.sys_wr_ready;
    assign wr_acc[1]    = u_b.u_tx.sys_wr_valid && u_b.u_tx.sys_wr_ready;
    assign wr_type[0]   = u_a.u_tx.sys_payload_type;
    assign wr_type[1]   = u_b.u_tx.sys_payload_type;
    assign sent_null[0] = u_a.u_tx.o_sent_null;
    assign sent_null[1] = u_b.u_tx.o_sent_null;

    // Monitor (por codec):
    //   started_cnt  entradas em Started desde o último clear
    //   first_bad    a primeira escrita depois de tx_enable não foi NULL
    //   conn_bad     entrou em Connecting sem o NULL na fifo
    //   reset_cnt    entradas em ErrorReset
    int          started_cnt [2];
    int          reset_cnt [2];
    int          first_bad [2];
    int          conn_bad [2];
    logic [1:0]  first_seen;
    e_link_state prev [2];

    task automatic clear_mon();
        for (int c = 0; c < 2; c++) begin
            started_cnt[c] = 0; reset_cnt[c] = 0; first_bad[c] = 0; conn_bad[c] = 0;
        end
    endtask

    initial begin
        clear_mon();
        first_seen = '0;
        prev[0] = LINK_ST_ERROR_RESET;
        prev[1] = LINK_ST_ERROR_RESET;
        forever begin
            @(negedge clk_sys);
            if (rst_n) begin
                for (int c = 0; c < 2; c++) begin
                    if (st[c] != prev[c]) begin
                        if (st[c] == LINK_ST_STARTED)     started_cnt[c]++;
                        if (st[c] == LINK_ST_ERROR_RESET) reset_cnt[c]++;
                        if (st[c] == LINK_ST_CONNECTING && !sent_null[c]) conn_bad[c]++;
                    end
                    // tx_enable cai: a próxima primeira escrita é de um novo link-up
                    if (!(st[c] inside {LINK_ST_STARTED, LINK_ST_CONNECTING, LINK_ST_RUN}))
                        first_seen[c] = 1'b0;
                    else if (wr_acc[c] && !first_seen[c]) begin
                        first_seen[c] = 1'b1;
                        if (wr_type[c] != PAYLOAD_NULL) first_bad[c]++;
                    end
                    prev[c] = st[c];
                end
            end
        end
    end

    // Tarefas auxiliares
    task tick(input int n = 1);
        repeat (n) begin
            @(posedge clk_sys); #1;
        end
    endtask

    task pass_fail(input string name, input logic ok, input string got);
        if (ok) begin
            $display("[PASS] %s: %s", name, got);
            n_pass++;
        end else begin
            $error("[FAIL] %s: %s", name, got);
            n_fail++;
        end
    endtask

    // espera os dois lados em Run (até 100 us)
    task automatic wait_run(output int cycles);
        cycles = 0;
        while (!(run[0] && run[1]) && cycles < 5000) begin tick(); cycles++; end
    endtask

    // derruba os dois lados e espera ErrorReset
    task automatic link_down();
        start = '0; auto = '0; dis = 2'b11;
        tick(10);
        dis = '0;
        tick(5);
    endtask

    // link-up com o lado `starter` em link_start e o outro em auto_start
    task automatic check_link_up(input string name, input logic [1:0] use_start, input logic [1:0] use_auto);
        int cycles;
        clear_mon();
        start = use_start; auto = use_auto;
        wait_run(cycles);
        tick(1000);   // fica em Run (20 us)
        pass_fail({name, ": os dois em Run"}, run[0] && run[1],
            $sformatf("estado A=%s B=%s depois de %0d ciclos", st[0].name(), st[1].name(), cycles));
        pass_fail({name, ": na primeira tentativa"},
            started_cnt[0] <= 1 && started_cnt[1] <= 1 && reset_cnt[0] == 0 && reset_cnt[1] == 0,
            $sformatf("Started A=%0d B=%0d, ErrorReset A=%0d B=%0d",
                      started_cnt[0], started_cnt[1], reset_cnt[0], reset_cnt[1]));
        pass_fail({name, ": primeiro caractere é NULL"}, first_bad[0] == 0 && first_bad[1] == 0,
            $sformatf("primeiro não-NULL A=%0d B=%0d", first_bad[0], first_bad[1]));
        pass_fail({name, ": Connecting só depois do NULL"}, conn_bad[0] == 0 && conn_bad[1] == 0,
            $sformatf("sem NULL A=%0d B=%0d", conn_bad[0], conn_bad[1]));
        pass_fail({name, ": sem erro de link"}, err == '0, $sformatf("err=%b", err));
    endtask

    // Sequência de testes
    initial begin
        int     t;
        logic   ok;
        logic [8:0] got [$];
        $dumpfile("waves/tb_codec_link.vcd");
        $dumpvars(0, tb_codec_link);

        rst_n = 1'b0;
        start = '0; auto = '0; dis = '0;
        tx_wr = '0; rx_rd = '0; tx_wdata = '0;
        tick(5);
        rst_n = 1'b1;

        // 1. A link_start, B auto_start (B passa por Started ao receber o NULL de A)
        check_link_up("T1 A start, B auto", 2'b01, 2'b10);

        // 2. papéis trocados
        link_down();
        check_link_up("T2 A auto, B start", 2'b10, 2'b01);

        // 3. os dois com link_start
        link_down();
        check_link_up("T3 os dois start", 2'b11, 2'b00);

        // 4. dado de A para B depois de Run
        rx_rd[1] = 1'b0;
        for (int i = 0; i < 3; i++) begin
            @(negedge clk_sys);
            tx_wdata[0] = (i == 0) ? 9'h0A5 : (i == 1) ? 9'h05A : CONST_EOP;
            tx_wr[0] = 1'b1;
            @(negedge clk_sys);
            tx_wr[0] = 1'b0;
        end
        for (t = 0; t < 2000 && got.size() < 3; t++) begin
            @(negedge clk_sys);
            rx_rd[1] = 1'b0;
            if (rx_valid[1]) begin
                got.push_back(rx_rdata[1]);
                rx_rd[1] = 1'b1;
            end
        end
        @(negedge clk_sys); rx_rd[1] = 1'b0;
        pass_fail("T4 pacote de A para B", got.size() == 3 && got[0] == 9'h0A5 && got[1] == 9'h05A && got[2] == CONST_EOP,
            $sformatf("%0d palavras recebidas", got.size()));

        // 5. LINK_DISABLE em Started: B parado, A fica em Started até o disable
        link_down();
        start = 2'b01; auto = '0;
        for (t = 0; t < 5000 && st[0] != LINK_ST_STARTED; t++) @(negedge clk_sys);
        dis[0] = 1'b1;
        tick(3);
        pass_fail("T5 LINK_DISABLE em Started vai para ErrorReset", st[0] == LINK_ST_ERROR_RESET,
            $sformatf("estado A=%s", st[0].name()));
        // 6,4 us depois ainda em ErrorReset (5.5.7.2 c.1)
        ok = 1'b1;
        for (int c = 0; c < 1000; c++) begin
            tick();
            if (st[0] != LINK_ST_ERROR_RESET) ok = 1'b0;
        end
        pass_fail("T5 desabilitado fica em ErrorReset (20 us)", ok, $sformatf("estado A=%s", st[0].name()));
        dis[0] = 1'b0;
        for (t = 0; t < 1000 && st[0] == LINK_ST_ERROR_RESET; t++) tick();
        pass_fail("T5 sai de ErrorReset depois de liberar", st[0] == LINK_ST_ERROR_WAIT,
            $sformatf("estado A=%s depois de %0d ciclos", st[0].name(), t));

        // 6. LINK_DISABLE em Connecting
        link_down();
        start = 2'b01; auto = 2'b10;
        for (t = 0; t < 5000 && st[0] != LINK_ST_CONNECTING; t++) @(negedge clk_sys);
        ok = st[0] == LINK_ST_CONNECTING;
        dis[0] = 1'b1;
        tick(3);
        pass_fail("T6 LINK_DISABLE em Connecting vai para ErrorReset", ok && st[0] == LINK_ST_ERROR_RESET,
            $sformatf("chegou em Connecting=%b, estado A=%s", ok, st[0].name()));
        dis[0] = 1'b0;

        // 7. de volta: link-up normal depois de tudo
        link_down();
        check_link_up("T7 de novo A start, B auto", 2'b01, 2'b10);

        $display("RESUMO: %0d PASS, %0d FAIL", n_pass, n_fail);
        if (n_fail == 0) $display("*** PASS ***");
        else             $display("*** FAIL ***");
        $finish;
    end

    initial begin
        #2_000_000;
        $fatal(1, "Timeout global da simulacao");
    end

endmodule
