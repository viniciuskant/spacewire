`timescale 1ns/1ps

// equivalência ciclo a ciclo: sw_out_arb x variantes do grupo 1 (mask, dbl, rot, sub)
module tb_sw_out_arb_eq;

    localparam int N_LANES  = 6;
    localparam int N_VAR    = 4;
    localparam int N_CYCLES = 200000;               // ciclos comparados por N
    localparam int N_LIST [0:N_LANES-1] = '{2, 4, 8, 16, 31, 32};
    localparam string VAR_NAME [0:N_VAR-1] = '{"sw_out_arb_mask", "sw_out_arb_dbl", "sw_out_arb_rot", "sw_out_arb_sub"};

    logic clk;
    int   n_pass = 0;
    int   n_fail = 0;
    int   seed_shown;
    logic [N_LANES-1:0] done = '0;                  // N terminou = 1

    initial clk = 0;
    always #10 clk = ~clk;   // 50 MHz (clk_system)

    // Tarefas auxiliares
    task automatic pass_fail(input string name, input logic ok, input string got);
        if (ok) begin
            $display("[PASS] %s: %s", name, got);
            n_pass++;
        end else begin
            $error("[FAIL] %s: %s", name, got);
            n_fail++;
        end
    endtask

    // O sw_out_arb e as variantes por N, com as mesmas entradas
    for (genvar g = 0; g < N_LANES; g++) begin : g_n
        localparam int N  = N_LIST[g];
        localparam int PW = $clog2(N + 1);

        logic          rst_n;
        logic [N:0]    req;
        logic          wr_en, marker;
        logic [N:0]    gnt_a;                       // a = sw_out_arb
        logic          busy_a;
        logic [PW-1:0] owner_a;
        logic [N:0]    gnt_v   [0:N_VAR-1];         // variantes, na ordem de VAR_NAME
        logic          busy_v  [0:N_VAR-1];
        logic [PW-1:0] owner_v [0:N_VAR-1];

        sw_out_arb #(.N_PORTS(N)) dut_a (
            .clk(clk), .rst_n(rst_n),
            .req_i(req), .wr_en_i(wr_en), .wr_marker_i(marker),
            .gnt_o(gnt_a), .busy_o(busy_a), .owner_o(owner_a)
        );

        sw_out_arb_mask #(.N_PORTS(N)) dut_mask (
            .clk(clk), .rst_n(rst_n),
            .req_i(req), .wr_en_i(wr_en), .wr_marker_i(marker),
            .gnt_o(gnt_v[0]), .busy_o(busy_v[0]), .owner_o(owner_v[0])
        );

        sw_out_arb_dbl #(.N_PORTS(N)) dut_dbl (
            .clk(clk), .rst_n(rst_n),
            .req_i(req), .wr_en_i(wr_en), .wr_marker_i(marker),
            .gnt_o(gnt_v[1]), .busy_o(busy_v[1]), .owner_o(owner_v[1])
        );

        sw_out_arb_rot #(.N_PORTS(N)) dut_rot (
            .clk(clk), .rst_n(rst_n),
            .req_i(req), .wr_en_i(wr_en), .wr_marker_i(marker),
            .gnt_o(gnt_v[2]), .busy_o(busy_v[2]), .owner_o(owner_v[2])
        );

        sw_out_arb_sub #(.N_PORTS(N)) dut_sub (
            .clk(clk), .rst_n(rst_n),
            .req_i(req), .wr_en_i(wr_en), .wr_marker_i(marker),
            .gnt_o(gnt_v[3]), .busy_o(busy_v[3]), .owner_o(owner_v[3])
        );

        int   mode;                                 // padrão de pedidos (0--6)
        int   n_dev [0:N_VAR-1];                    // ciclos com desvio, por variante
        int   n_gnt;                                // concessões
        int   n_pair;                               // pares (último, vencedor) já vistos
        int   last;                                 // último dono (N depois do reset)
        logic busy_d;                               // busy no ciclo anterior
        logic seen [0:N][0:N];

        // Pedidos novos a cada ciclo; o modo muda a cada 64 ciclos em média
        task automatic drive();
            if ($urandom_range(0, 63) == 0) mode = $urandom_range(0, 6);
            for (int i = 0; i <= N; i++) begin
                case (mode)
                    0:       req[i] = 1'($urandom_range(0, 1));             // denso
                    1:       req[i] = ($urandom_range(0, N) == 0);          // esparso
                    2:       req[i] = 1'b1;                                 // todos
                    3:       req[i] = 1'b0;                                 // ninguém
                    4:       req[i] = 1'b0;                                 // um só, sorteado abaixo
                    5:       if ($urandom_range(0, 15) == 0) req[i] = ~req[i]; // muda devagar
                    default: req[i] = ($urandom_range(0, 3) == 0) || gnt_a[i]; // dono segura
                endcase
            end
            if (mode == 4) req[$urandom_range(0, N)] = 1'b1;
            // escrita e marcador soltos: também sem dono e marcador sem escrita
            wr_en  = 1'($urandom_range(0, 1));
            marker = ($urandom_range(0, 3) == 0);
            rst_n  = ($urandom_range(0, 1999) != 0);  // reset de 1 ciclo no meio
        endtask

        initial begin
            mode = 0; n_gnt = 0; n_pair = 0; last = N; busy_d = 1'b0;
            for (int v = 0; v < N_VAR; v++) n_dev[v] = 0;
            for (int i = 0; i <= N; i++) for (int j = 0; j <= N; j++) seen[i][j] = 1'b0;
            rst_n = 1'b0; req = '0; wr_en = 1'b0; marker = 1'b0;
            repeat (3) @(negedge clk);

            for (int c = 0; c < N_CYCLES; c++) begin
                @(negedge clk);
                drive();
                #5;      // entradas novas já estáveis: pega também caminho combinacional até a saída
                for (int v = 0; v < N_VAR; v++) begin
                    if (gnt_a !== gnt_v[v] || busy_a !== busy_v[v] || owner_a !== owner_v[v]) begin
                        if (n_dev[v] == 0)
                            pass_fail($sformatf("N=%0d %s", N, VAR_NAME[v]), 1'b0,
                                      $sformatf("ciclo %0d: sw_out_arb gnt=%b busy=%b owner=%0d, variante gnt=%b busy=%b owner=%0d (último dono %0d)",
                                                c, gnt_a, busy_a, owner_a, gnt_v[v], busy_v[v], owner_v[v], last));
                        n_dev[v]++;
                    end
                end
                if (!rst_n) begin
                    last = N;
                end else if (busy_a && !busy_d) begin
                    n_gnt++;
                    if (!seen[last][owner_a]) begin
                        seen[last][owner_a] = 1'b1;
                        n_pair++;
                    end
                    last = int'(owner_a);
                end
                busy_d = busy_a;
            end

            for (int v = 0; v < N_VAR; v++) begin
                if (n_dev[v] == 0)
                    pass_fail($sformatf("N=%0d %s", N, VAR_NAME[v]), 1'b1,
                              $sformatf("%0d ciclos iguais, %0d concessões", N_CYCLES, n_gnt));
                else
                    $display("       N=%0d %s: %0d de %0d ciclos com desvio", N, VAR_NAME[v], n_dev[v], N_CYCLES);
            end
            // cada último dono já foi seguido por cada vencedor: a máscara foi testada em todas as posições
            pass_fail($sformatf("N=%0d cobertura (último dono, vencedor)", N), n_pair == (N + 1) * (N + 1),
                      $sformatf("%0d de %0d pares", n_pair, (N + 1) * (N + 1)));
            done[g] = 1'b1;
        end
    end

    // Resumo
    initial begin
        if (!$value$plusargs("verilator+seed+%d", seed_shown)) seed_shown = -1;
        $display("tb_sw_out_arb_eq: semente=%0d, %0d ciclos por N", seed_shown, N_CYCLES);
        wait (&done);
        $display("--------------------------------------------");
        $display("RESUMO: %0d PASS, %0d FAIL", n_pass, n_fail);
        if (n_fail == 0) $display("*** PASS ***");
        else             $display("*** FAIL (%0d erros totais) ***", n_fail);
        $finish;
    end

    // Timeout global
    initial begin
        #(20 * (N_CYCLES + 1000));
        $error("[FAIL] Timeout global da simulação");
        $fatal(1, "RESUMO: %0d PASS, %0d FAIL (parou no timeout)", n_pass, n_fail);
    end

endmodule
