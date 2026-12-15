`timescale 1ns/1ps

// árbitro de consultas + mem_router (porta B da SRAM)
module tb_lookup_arb;

    logic clk, rst_n;
    int   n_pass = 0;
    int   n_fail = 0;

    initial clk = 0;
    always #10 clk = ~clk;   // 50 MHz (clk_system)

    localparam int N  = 4;
    localparam int PW = $clog2(N + 1);

    // RMAP (só escrita na tabela)
    logic        rmap_wen = 1'b0;
    logic [8:0]  rmap_addr = '0;
    logic [31:0] rmap_wdata = '0;

    // entradas
    logic [N:0]         req = '0;
    logic [N:0][7:0]    addr = '0;
    logic [N:0]         done;
    logic [PW-1:0]      port;

    logic [7:0]  sram_addr;
    logic        sram_ren;
    logic [31:0] sram_data;

    lookup_arb #(.N_PORTS(N)) dut (
        .clk(clk), .rstn(rst_n),
        .req(req), .addr(addr), .done(done), .port(port),
        .lookup_addr(sram_addr), .lookup_ren(sram_ren), .lookup_data(sram_data)
    );

    // verilator lint_off PINCONNECTEMPTY
    mem_router #(.N_PORTS(N)) mem (
        .clk(clk), .rstn(rst_n),
        .rmap_addr(rmap_addr), .rmap_wdata(rmap_wdata), .rmap_rdata(),
        .rmap_ren(1'b0), .rmap_wen(rmap_wen),
        .lookup_addr(sram_addr), .lookup_ren(sram_ren), .lookup_data(sram_data),
        .link_state('0), .link_err('0),
        .tc_reg('0),
        .link_disable(), .link_start(), .link_autostart(), .link_run_div()
    );
    // verilator lint_on PINCONNECTEMPTY

    logic [PW-1:0] model [32:254];   // tabela esperada

    task tick();
        @(posedge clk); #1;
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

    task prog(input logic [7:0] a, input logic [PW-1:0] p);
        rmap_wen = 1'b1; rmap_addr = {1'b0, a}; rmap_wdata = 32'(p);
        tick();
        rmap_wen = 1'b0;
        model[a] = p;
    endtask

    // Monitor: cada entrada segura req/addr até done; confere porta, espera e concessões
    int   wait_cyc [N:0];
    int   max_wait = 0;
    int   n_done = 0;
    int   n_bad_port = 0;
    int   n_bad_done = 0;      // done sem pedido ou mais de um por ciclo
    int   n_served [N:0];
    logic random_mode = 1'b0;

    initial forever begin
        @(negedge clk);
        if (rst_n) begin
            if ($countones(done) > 1) n_bad_done++;
            for (int i = 0; i <= N; i++) begin
                if (done[i]) begin
                    if (!req[i]) n_bad_done++;
                    if (port !== model[addr[i]]) n_bad_port++;
                    n_done++;
                    n_served[i]++;
                    if (wait_cyc[i] > max_wait) max_wait = wait_cyc[i];
                    wait_cyc[i] = 0;
                    req[i] = 1'b0;     // cai depois do done (como o sw_in_ctrl)
                end else if (req[i]) begin
                    wait_cyc[i]++;
                end else if (random_mode && ($urandom_range(3) == 0)) begin
                    req[i]  = 1'b1;
                    addr[i] = 8'($urandom_range(254, 32));
                end
            end
        end
    end

    initial begin
        logic ok;
        string msg;
        $dumpfile("waves/tb_lookup_arb.vcd");
        $dumpvars(0, tb_lookup_arb);

        for (int i = 0; i <= N; i++) begin wait_cyc[i] = 0; n_served[i] = 0; end
        rst_n = 1'b0;
        repeat (2) tick();
        rst_n = 1'b1;
        tick();

        // tabela: limpa (o RMAP faz isso no reset) e grava rotas
        for (int a = 32; a <= 254; a++) prog(8'(a), '0);
        for (int a = 32; a <= 254; a++) if (a % 3 != 0) prog(8'(a), PW'(1 + a % N));

        // 1. Um pedido sozinho: done 2 ciclos depois do req
        @(negedge clk); addr[2] = 8'd40; req[2] = 1'b1; #1;
        ok = sram_ren && sram_addr == 8'd40;   // grant combinacional
        msg = $sformatf("ren=%b addr=%0d", sram_ren, sram_addr);
        repeat (2) tick();
        pass_fail("T1 grant no mesmo ciclo do req", ok, msg);
        pass_fail("T1 resultado no ciclo seguinte", n_done == 1 && n_bad_port == 0,
                  $sformatf("done=%0d portas erradas=%0d", n_done, n_bad_port));

        // 2. Todos pedem juntos: um por ciclo, cada um uma vez, ordem circular
        repeat (3) tick();
        n_done = 0; max_wait = 0;
        @(negedge clk);
        for (int i = 0; i <= N; i++) begin addr[i] = 8'(50 + i); req[i] = 1'b1; end
        repeat (N + 4) tick();
        pass_fail("T2 cada entrada atendida uma vez", n_done == N + 1 && req == '0,
                  $sformatf("done=%0d req=%b", n_done, req));
        pass_fail("T2 espera máxima N ciclos", max_wait <= N + 1,
                  $sformatf("espera máxima=%0d", max_wait));
        pass_fail("T2 portas certas", n_bad_port == 0, $sformatf("%0d erradas", n_bad_port));

        // 3. Sem rota (múltiplo de 3) devolve 0
        n_done = 0;
        @(negedge clk); addr[3] = 8'd99; req[3] = 1'b1;
        repeat (3) tick();
        pass_fail("T3 sem rota = 0", n_done == 1 && n_bad_port == 0,
                  $sformatf("done=%0d erradas=%0d", n_done, n_bad_port));

        // 4. Aleatório: pedidos e escritas do RMAP misturados
        for (int i = 0; i <= N; i++) n_served[i] = 0;
        n_done = 0; max_wait = 0; n_bad_port = 0; n_bad_done = 0;
        random_mode = 1'b1;
        for (int c = 0; c < 3000; c++) begin
            if ($urandom_range(7) == 0) begin
                logic [7:0] a;
                a = 8'($urandom_range(254, 32));
                // não regrava rota de quem está esperando (o resultado poderia ser o novo ou o antigo)
                ok = 1'b1;
                for (int i = 0; i <= N; i++) if (req[i] && addr[i] == a) ok = 1'b0;
                if (ok) prog(a, PW'($urandom_range(N)));
                else    tick();
            end else begin
                tick();
            end
        end
        random_mode = 1'b0;
        repeat (N + 4) tick();
        ok = 1'b1;
        msg = "";
        for (int i = 0; i <= N; i++) begin
            msg = {msg, $sformatf("%0d ", n_served[i])};
            if (n_served[i] < 100) ok = 1'b0;
        end
        pass_fail("T4 todas as entradas atendidas", ok, {"atendidas: ", msg});
        pass_fail("T4 portas certas", n_bad_port == 0, $sformatf("%0d de %0d erradas", n_bad_port, n_done));
        pass_fail("T4 done one-hot e só com pedido", n_bad_done == 0, $sformatf("%0d erros", n_bad_done));
        pass_fail("T4 espera máxima N ciclos", max_wait <= N + 1, $sformatf("espera máxima=%0d", max_wait));
        pass_fail("T4 nenhum pedido pendurado", req == '0, $sformatf("req=%b", req));

        $display("RESUMO: %0d PASS, %0d FAIL", n_pass, n_fail);
        $finish;
    end

endmodule
