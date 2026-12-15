`timescale 1ns/1ps

// registradores do roteador no mem_router (0x100--0x109)
module tb_mem_router;

    logic clk, rst_n;
    int   n_pass = 0;
    int   n_fail = 0;

    initial clk = 0;
    always #10 clk = ~clk;   // 50 MHz (clk_system)

    localparam int N4  = 4;
    localparam int N31 = 31;

    // barramento RMAP e porta B (lookup) iguais para os dois DUTs
    logic [8:0]  addr    = '0;
    logic [31:0] wdata   = '0;
    logic        ren     = 1'b0;
    logic        wen     = 1'b0;
    logic [7:0]  lk_addr = '0;
    logic        lk_ren  = 1'b0;
    logic [5:0]  tc4     = '0;   // tc_reg do sw_tc_unit
    logic [5:0]  tc31    = '0;
    logic [31:0] rd4, rd31;      // rmap_rdata
    logic [31:0] lk4, lk31;      // lookup_data (linha da SRAM)
    logic        tc_en4;

    // verilator lint_off PINCONNECTEMPTY
    // dut4: N = 4, identidade padrão
    mem_router #(.N_PORTS(N4)) m4 (
        .clk(clk), .rstn(rst_n),
        .rmap_addr(addr), .rmap_wdata(wdata), .rmap_rdata(rd4),
        .rmap_ren(ren), .rmap_wen(wen),
        .lookup_addr(lk_addr), .lookup_ren(lk_ren), .lookup_data(lk4),
        .link_state('0), .link_err('0),
        .link_disable(), .link_start(), .link_autostart(), .link_run_div(),
        .tc_en(tc_en4), .tc_reg(tc4)
    );

    // dut31: N = 31, identidade não padrão (pega valor fixo no lugar do parâmetro)
    mem_router #(.N_PORTS(N31), .DESIGN_ID(16'h1234), .VERSION_MAJOR(8'd2),
                 .VERSION_MINOR(8'd7), .MANUFACTURER_ID(16'hBEEF)) m31 (
        .clk(clk), .rstn(rst_n),
        .rmap_addr(addr), .rmap_wdata(wdata), .rmap_rdata(rd31),
        .rmap_ren(ren), .rmap_wen(wen),
        .lookup_addr(lk_addr), .lookup_ren(lk_ren), .lookup_data(lk31),
        .link_state('0), .link_err('0),
        .link_disable(), .link_start(), .link_autostart(), .link_run_div(),
        .tc_en(), .tc_reg(tc31)
    );
    // verilator lint_on PINCONNECTEMPTY

    // Tarefas auxiliares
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

    // Leitura RMAP: ren por 1 ciclo; o dado vale logo depois da borda e segura até a próxima leitura
    task rd(input logic [8:0] a);
        addr = a; ren = 1'b1;
        tick();
        ren = 1'b0;
    endtask

    task wr(input logic [8:0] a, input logic [31:0] d);
        addr = a; wdata = d; wen = 1'b1;
        tick();
        wen = 1'b0;
    endtask

    // Linha r da SRAM pela porta B: mostra se uma escrita chegou na SRAM
    task lk(input logic [7:0] r);
        lk_addr = r; lk_ren = 1'b1;
        tick();
        lk_ren = 1'b0;
    endtask

    task check_rd(input string name, input logic [8:0] a, input logic [31:0] e4, input logic [31:0] e31);
        rd(a);
        pass_fail(name, rd4 === e4 && rd31 === e31,
                  $sformatf("0x%03h: N=4 %08h (esperado %08h), N=31 %08h (esperado %08h)",
                            a, rd4, e4, rd31, e31));
    endtask

    // Sequência de testes
    initial begin
        logic [8:0]  ro [5];          // só-leitura
        logic [31:0] row4 [5];        // linha da SRAM antes da escrita
        logic [31:0] row31 [5];
        logic        ok;
        string       msg;

        ro = '{9'h100, 9'h101, 9'h103, 9'h104, 9'h105};
        rst_n = 1'b0;
        repeat (2) tick();
        rst_n = 1'b1;
        tick();

        // 1. Depois do reset, sem varredura do RMAP
        check_rd("T1 0x100 NETWORK_DISCOVERY: tipo 0x01 e N_PORTS", 9'h100, 32'h0000_0104, 32'h0000_011F);
        check_rd("T1 0x101 ROUTER_IDENTITY: DESIGN_ID e versão", 9'h101, 32'h5357_0100, 32'h1234_0207);
        check_rd("T1 0x105 DEVICE_MANUFACTURER_ID", 9'h105, 32'h0000_0000, 32'h0000_BEEF);
        check_rd("T1 0x103 ERROR_ACTIVE = 0 (bits da fase 4 pendentes)", 9'h103, '0, '0);
        check_rd("T1 0x104 TIME_CODE = tc_reg (0)", 9'h104, '0, '0);
        check_rd("T1 0x107 TC_EN = 1", 9'h107, 32'h1, 32'h1);
        check_rd("T1 0x001 palavra da porta 1 no reset", 9'h001, 32'h0000_0136, 32'h0000_0136);
        check_rd("T1 0x10A fora do mapa lê 0", 9'h10A, '0, '0);

        // 2. 0x104 vivo; sem ren o dado não muda, nem com tc_reg e endereço mudando
        tc4 = 6'd37; tc31 = 6'd12;
        check_rd("T2 0x104 = tc_reg (37 / 12)", 9'h104, 32'd37, 32'd12);
        tc4 = 6'd63; tc31 = 6'd0;
        addr = 9'h100;
        repeat (3) tick();
        pass_fail("T2 dado segura até a próxima leitura", rd4 === 32'd37 && rd31 === 32'd12,
                  $sformatf("N=4 %0d, N=31 %0d", rd4, rd31));
        check_rd("T2 0x104 = tc_reg (63 / 0)", 9'h104, 32'd63, 32'd0);

        // 3. Escrita nos só-leitura: ignorada e não chega nas linhas 0x00, 0x01, 0x03--0x05 da SRAM
        foreach (ro[i]) begin
            lk(ro[i][7:0]);
            row4[i] = lk4; row31[i] = lk31;
        end
        foreach (ro[i]) wr(ro[i], 32'hDEAD_BEEF);
        tick();
        ok  = 1'b1;
        msg = "";
        foreach (ro[i]) begin
            lk(ro[i][7:0]);
            if (lk4 !== row4[i] || lk31 !== row31[i] || lk4 === 32'hDEAD_BEEF || lk31 === 32'hDEAD_BEEF) ok = 1'b0;
            msg = $sformatf("%slinha %02h: %08h/%08h ", msg, ro[i][7:0], lk4, lk31);
        end
        pass_fail("T3 escrita em 0x100, 0x101, 0x103--0x105 não grava a SRAM", ok, msg);
        check_rd("T3 0x100 mantido", 9'h100, 32'h0000_0104, 32'h0000_011F);
        check_rd("T3 0x101 mantido", 9'h101, 32'h5357_0100, 32'h1234_0207);
        check_rd("T3 0x103 mantido", 9'h103, '0, '0);
        check_rd("T3 0x104 mantido (tc_reg)", 9'h104, 32'd63, 32'd0);
        check_rd("T3 0x105 mantido", 9'h105, 32'h0000_0000, 32'h0000_BEEF);

        // 4. Graváveis: 0x102, 0x106, 0x108, 0x109 na SRAM (linha = endereço - 0x100); 0x107 no flip-flop
        wr(9'h102, 32'h0102_A5A5);
        wr(9'h106, 32'h0106_5A5A);
        wr(9'h108, 32'h0108_C3C3);
        wr(9'h109, 32'h0000_00AA);
        check_rd("T4 0x102 ROUTER_CONTROL", 9'h102, 32'h0102_A5A5, 32'h0102_A5A5);
        check_rd("T4 0x106 GENERAL_PURPOSE", 9'h106, 32'h0106_5A5A, 32'h0106_5A5A);
        check_rd("T4 0x108 CLOCK_CONTROL", 9'h108, 32'h0108_C3C3, 32'h0108_C3C3);
        check_rd("T4 0x109 DESTINATION_KEY", 9'h109, 32'h0000_00AA, 32'h0000_00AA);
        lk(8'h09);
        pass_fail("T4 0x109 na linha 0x09 da SRAM", lk4 === 32'hAA && lk31 === 32'hAA,
                  $sformatf("%08h/%08h", lk4, lk31));
        wr(9'h107, 32'h0);
        check_rd("T4 0x107 = 0 escrito", 9'h107, 32'h0, 32'h0);
        pass_fail("T4 tc_en = 0", tc_en4 === 1'b0, $sformatf("tc_en=%b", tc_en4));
        wr(9'h107, 32'h1);
        check_rd("T4 0x107 = 1 de novo", 9'h107, 32'h1, 32'h1);
        pass_fail("T4 tc_en = 1", tc_en4 === 1'b1, $sformatf("tc_en=%b", tc_en4));

        // Resumo
        $display("--------------------------------------------");
        $display("RESUMO: %0d PASS, %0d FAIL", n_pass, n_fail);
        if (n_fail == 0) $display("*** PASS ***");
        else             $display("*** FAIL (%0d erros totais) ***", n_fail);
        $finish;
    end

    // Timeout global
    initial begin
        #100000;
        $error("[FAIL] Timeout global da simulação");
        $fatal(1, "RESUMO: %0d PASS, %0d FAIL (parou no timeout)", n_pass, n_fail);
    end

endmodule
