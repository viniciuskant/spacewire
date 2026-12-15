`timescale 1ns/1ps

// time-codes pelo sw_top: um nó externo em cada porta, sw_tc_unit e repasse até os nós
module tb_sw_top_tc;

    localparam int N_PORTS = 4;
    localparam int RX_AW   = 6;
    localparam int TX_AW   = 6;
    localparam int PW      = $clog2(N_PORTS + 1);

    localparam int SEND_TIMEOUT   = 200000;         // ciclos esperando a tx_fifo do nó
    localparam int DRAIN_TIMEOUT  = 400000;         // ciclos sem progresso no placar
    localparam int SETTLE_TIMEOUT = 20000;          // ciclos até um time-code terminar de chegar
    localparam int SETTLE_QUIET   = 300;            // ciclos calmos depois do último esperado
    localparam int MAX_FAIL_PRINT = 30;

    localparam logic [N_PORTS:1] ALL_PORTS = '1;

    int n_pass = 0;
    int n_fail = 0;
    int n_fail_printed = 0;

    // Clocks e resets (iguais ao tb_sw_top)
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

    int cyc = 0;                                    // ciclos do clk_sys desde o início
    always @(posedge clk_sys) cyc <= cyc + 1;

    // DUT
    logic [N_PORTS:1] spw_d_i, spw_s_i, spw_d_o, spw_s_o;

    sw_top #(
        .N_PORTS(N_PORTS),
        .RX_AW(RX_AW),
        .TX_AW(TX_AW)
    ) dut (
        .clk_sys(clk_sys),
        .clk_tx(clk_tx),
        .rstn(rst_sys_n),           // reset único, sincronizado dentro do sw_top
        .i_D(spw_d_i),
        .i_S(spw_s_i),
        .o_D(spw_d_o),
        .o_S(spw_s_o)
    );

    // Nós externos: um codec em cada porta 1..N
    logic       n_tx_wr    [1:N_PORTS];
    logic [8:0] n_tx_wdata [1:N_PORTS];
    logic       n_tx_full  [1:N_PORTS];
    logic       n_rx_rd    [1:N_PORTS];
    logic [8:0] n_rx_data  [1:N_PORTS];
    logic       n_rx_valid [1:N_PORTS];
    logic       n_link_run [1:N_PORTS];
    logic       n_link_start;
    logic [6:0] ext_run_div;

    logic [N_PORTS:1] n_tick;                       // tick para o nó mandar = 1 (1 ciclo)
    logic [7:0]       n_tc     [1:N_PORTS];         // time-code a mandar (flags + tempo)
    logic [N_PORTS:1] n_otick;                      // nó recebeu time-code = 1 (pulso)
    logic [7:0]       n_otc    [1:N_PORTS];         // valor recebido pelo nó
    logic [N_PORTS:1] n_link_dis;                   // link_disable do nó = 1 (TC7)

    for (genvar p = 1; p <= N_PORTS; p++) begin : g_node
        codec #(
            .RX_AW(RX_AW),
            .TX_AW(TX_AW)
        ) u_node (
            .i_sys_clk(clk_sys),
            .i_tx_clk(clk_tx),
            .i_sys_rstn(rst_sys_n),
            .i_tx_rstn(rst_tx_n),
            .i_D(spw_d_o[p]),
            .i_S(spw_s_o[p]),
            .o_D(spw_d_i[p]),
            .o_S(spw_s_i[p]),
            .i_tx_wr(n_tx_wr[p]),
            .i_tx_wdata(n_tx_wdata[p]),
            .o_tx_full(n_tx_full[p]),
            .i_rx_rd(n_rx_rd[p]),
            .o_rx_rdata(n_rx_data[p]),
            .o_rx_valid(n_rx_valid[p]),
            .i_tick(n_tick[p]),
            .i_timecode(n_tc[p]),
            .o_tick(n_otick[p]),
            .o_timecode(n_otc[p]),
            .i_link_start(n_link_start),
            .i_auto_start(1'b0),
            .i_link_disable(n_link_dis[p]),
            .i_run_div(ext_run_div),
            .o_link_state(),
            .o_link_run(n_link_run[p]),
            .o_link_error()
        );
    end

    // load do tx_timecode_slot: tick sem load no mesmo ciclo é descartado pelo codec
    logic [N_PORTS:1] node_slot_load;               // slot do nó p carrega o tick = 1
    logic [N_PORTS:1] dut_slot_load;                // slot da porta p do DUT carrega o tc_send = 1

    for (genvar p = 1; p <= N_PORTS; p++) begin : g_probe
        assign node_slot_load[p] = g_node[p].u_node.u_tx.u_slot.load;
        assign dut_slot_load[p]  = dut.g_codec[p].u_codec.u_tx.u_slot.load;
    end

    // Configuração do teste
    int  cfg_run_div;
    bit  cfg_bp;            // pausas de leitura nos nós no TC10
    int  cfg_tc9_n;
    int  cfg_tc10_n;
    int  cfg_tc10_period;
    int  cfg_tc11_pairs;
    int  seed_shown;

    // Tarefas auxiliares
    task automatic tick(input int cycles = 1);
        repeat (cycles) @(posedge clk_sys);
    endtask

    function automatic void fail(input string msg);
        n_fail++;
        if (n_fail_printed < MAX_FAIL_PRINT) begin
            $error("[FAIL] %s", msg);
            n_fail_printed++;
            if (n_fail_printed == MAX_FAIL_PRINT)
                $display("(limite de %0d mensagens de falha atingido; as próximas só são contadas)", MAX_FAIL_PRINT);
        end
    endfunction

    task automatic pass_fail(input string name, input bit ok, input string msg);
        if (ok) begin
            $display("[PASS] %s: %s", name, msg);
            n_pass++;
        end else begin
            n_fail++;
            $error("[FAIL] %s: %s", name, msg);
        end
    endtask

    function automatic logic [N_PORTS:1] port_bit(input int p);
        logic [N_PORTS:1] m;
        m = '0;
        m[p] = 1'b1;
        return m;
    endfunction

    function automatic string mask_str(input logic [N_PORTS:1] m);
        string s;
        s = "";
        for (int p = 1; p <= N_PORTS; p++)
            if (m[p]) s = (s == "") ? $sformatf("%0d", p) : $sformatf("%s,%0d", s, p);
        return (s == "") ? "nenhum" : s;
    endfunction

    // Placar de time-codes
    typedef struct packed {
        logic [7:0] v;        // byte do time-code (flags + tempo)
        int         t;        // ciclo do tick no nó de origem
        int         org;      // nó de origem (1--N)
    } tc_rec_t;

    tc_rec_t src_q [1:N_PORTS][$];      // mandados pelo nó p, ainda não vistos no codec p do DUT
    tc_rec_t dlv_q [1:N_PORTS][$];      // repassados para a porta p, ainda não vistos no nó p
    logic [7:0] rx_log [1:N_PORTS][$];  // tudo que o nó p recebeu, em ordem
    int rx_mark [1:N_PORTS];            // tamanho do rx_log no início do caso
    int got_cyc [1:N_PORTS];            // ciclo do último o_tick do codec p do DUT (TC9)

    // modelo do sw_tc_unit (estado depois da última borda de subida)
    logic [5:0]       m_reg;            // tc_reg esperado
    logic [7:0]       m_val;            // tc_tx esperado
    logic [N_PORTS:1] m_send;           // tc_send esperado
    int               m_src;            // porta escolhida no último ciclo com tc_got
    tc_rec_t          m_rec;            // tick de origem da porta escolhida

    int n_tc_sent   = 0;                // ticks mandados pelos nós
    int n_tc_in     = 0;                // o_tick nos codecs do DUT
    int n_fwd       = 0;                // ciclos com tc_send != 0
    int n_dlv       = 0;                // time-codes recebidos certos pelos nós
    int n_spur      = 0;                // espúrios, duplicados ou com valor errado
    int fwd_mark    = 0;

    // perdas: 0 = slot do nó cheio, 1 = nó -> DUT, 2 = slot do DUT cheio, 3 = DUT -> nó
    int loss_cnt [0:3];
    string loss_name [0:3];
    bit tc11_on = 0;                    // perdas só contadas (TC11)
    bit tc10_on = 0;                    // latência vai para a estatística do TC10

    // latência (ciclos do clk_sys), [tráfego][destino]
    int     lat_n [0:1][0:1];           // tráfego: 0 = TC1--TC9, 1 = TC10; destino: 0 = nó 1 (DUT a 10 Mb/s), 1 = nós 2--N
    longint lat_sum [0:1][0:1];
    int     lat_max [0:1][0:1];
    int     lat_min [0:1][0:1];

    function automatic void loss(input int kind, input string msg);
        loss_cnt[kind]++;
        if (!tc11_on) fail($sformatf("perda (%s): %s", loss_name[kind], msg));
    endfunction

    function automatic int find_v(input tc_rec_t q[$], input logic [7:0] v);
        for (int i = 0; i < q.size(); i++) if (q[i].v == v) return i;
        return -1;
    endfunction

    // Monitor de time-codes, na descida: entradas do próximo posedge e saídas do último já estáveis
    always @(negedge clk_sys) begin
        if (rst_sys_n !== 1'b1) begin
            m_reg  = '0;
            m_val  = '0;
            m_send = '0;
            m_src  = 0;
            m_rec  = '0;
        end else begin
            logic             got;
            int               src;
            logic [7:0]       v;
            tc_rec_t          rec_in [1:N_PORTS];
            tc_rec_t          r;
            int               k;

            // nós: tick -> slot do TX do nó
            for (int p = 1; p <= N_PORTS; p++) begin
                if (n_tick[p]) begin
                    n_tc_sent++;
                    if (node_slot_load[p]) begin
                        r.v = n_tc[p]; r.t = cyc; r.org = p;
                        src_q[p].push_back(r);
                    end else begin
                        loss(0, $sformatf("nó %0d: tick 0x%02h com o slot do TX cheio", p, n_tc[p]));
                    end
                end
            end

            // sw_tc_unit: saídas iguais ao modelo
            if (dut.tc_send !== m_send)
                fail($sformatf("sw_tc_unit: tc_send=%b, esperado %b (origem %0d, tc_reg=%0d, tc_en_i=%b)",
                               dut.tc_send, m_send, m_src, m_reg, dut.u_tc.tc_en_i));
            if (dut.tc_tx !== m_val)
                fail($sformatf("sw_tc_unit: tc_tx=0x%02h, esperado 0x%02h", dut.tc_tx, m_val));
            if (dut.tc_reg !== m_reg)
                fail($sformatf("sw_tc_unit: tc_reg=%0d, esperado %0d", dut.tc_reg, m_reg));

            // repasse: tc_send -> slot do TX da porta j
            if (dut.tc_send != '0) begin
                n_fwd++;
                if (m_src >= 1 && dut.tc_send[m_src])
                    fail($sformatf("repasse de 0x%02h voltou à origem (porta %0d, tc_send=%b)",
                                   dut.tc_tx, m_src, dut.tc_send));
                for (int j = 1; j <= N_PORTS; j++) begin
                    if (dut.tc_send[j]) begin
                        if (dut_slot_load[j]) begin
                            r.v = dut.tc_tx; r.t = m_rec.t; r.org = m_src;
                            dlv_q[j].push_back(r);
                        end else begin
                            loss(2, $sformatf("porta %0d do DUT: repasse 0x%02h com o slot do TX cheio", j, dut.tc_tx));
                        end
                    end
                end
            end

            // entrada: o_tick dos codecs do DUT
            got = 1'b0;
            src = 0;
            v   = '0;
            for (int p = N_PORTS; p >= 1; p--) begin           // de cima para baixo (menor vence)
                rec_in[p] = '0;
                if (dut.tc_got[p]) begin
                    n_tc_in++;
                    got_cyc[p] = cyc;
                    k = find_v(src_q[p], dut.tc_rx[p]);
                    if (k < 0) begin
                        fail($sformatf("porta %0d do DUT: time-code 0x%02h que o nó %0d não mandou",
                                       p, dut.tc_rx[p], p));
                        rec_in[p].t = cyc; rec_in[p].org = p; rec_in[p].v = dut.tc_rx[p];
                    end else begin
                        for (int i = 0; i < k; i++)
                            loss(1, $sformatf("nó %0d -> DUT: 0x%02h sumiu (chegou 0x%02h depois)",
                                              p, src_q[p][0].v, dut.tc_rx[p]));
                        repeat (k) void'(src_q[p].pop_front());
                        rec_in[p] = src_q[p].pop_front();
                    end
                    if (dut.tc_rx[p][7:6] == 2'b00) begin   // flags != 00: rastreado, mas não disputa a escolha
                        got = 1'b1;
                        src = p;
                        v   = dut.tc_rx[p];
                    end
                end
            end

            // modelo: próximo estado do sw_tc_unit
            m_send = '0;
            if (got) begin
                m_src = src;
                m_rec = rec_in[src];
                if (v[5:0] == 6'(m_reg + 6'd1) && dut.u_tc.tc_en_i === 1'b1) begin
                    m_send = dut.link_run_codec & ~port_bit(src);
                    m_val  = v;
                end
                m_reg = v[5:0];
            end

            // nós: o_tick
            for (int p = 1; p <= N_PORTS; p++) begin
                if (n_otick[p]) begin
                    rx_log[p].push_back(n_otc[p]);
                    k = find_v(dlv_q[p], n_otc[p]);
                    if (k < 0) begin
                        n_spur++;
                        fail($sformatf("nó %0d: time-code 0x%02h sem repasse correspondente (espúrio, duplicado ou valor trocado; pendentes %0d)",
                                       p, n_otc[p], dlv_q[p].size()));
                    end else begin
                        for (int i = 0; i < k; i++)
                            loss(3, $sformatf("DUT -> nó %0d: 0x%02h sumiu (chegou 0x%02h depois)",
                                              p, dlv_q[p][0].v, n_otc[p]));
                        repeat (k) void'(dlv_q[p].pop_front());
                        r = dlv_q[p].pop_front();
                        if (r.org == p)
                            fail($sformatf("nó %0d recebeu o próprio time-code 0x%02h", p, r.v));
                        n_dlv++;
                        if (!tc11_on) begin
                            int b;
                            int g;
                            int l;
                            b = tc10_on ? 1 : 0;
                            g = (p == 1) ? 0 : 1;
                            l = cyc - r.t;
                            lat_n[b][g]++;
                            lat_sum[b][g] += longint'(l);
                            if (l > lat_max[b][g]) lat_max[b][g] = l;
                            if (l < lat_min[b][g]) lat_min[b][g] = l;
                        end
                    end
                end
            end
        end
    end

    // Estímulo de time-codes
    // tick de 1 ciclo no nó p; sobe 2 ns depois do posedge: estável na descida
    task automatic send_tc(input int p, input logic [7:0] v);
        @(posedge clk_sys); #2;
        n_tc[p]   = v;
        n_tick[p] = 1'b1;
        @(posedge clk_sys); #2;
        n_tick[p] = 1'b0;
    endtask

    // dois nós na mesma borda (TC9)
    task automatic send_tc_two(input int p1, input int p2, input logic [7:0] v);
        @(posedge clk_sys); #2;
        n_tc[p1] = v; n_tc[p2] = v;
        n_tick[p1] = 1'b1; n_tick[p2] = 1'b1;
        @(posedge clk_sys); #2;
        n_tick[p1] = 1'b0; n_tick[p2] = 1'b0;
    endtask

    // TC9b: tick no nó p1 e, ofs ciclos depois, no nó p2 (ofs < 0: p2 antes)
    task automatic send_tc_two_ofs(input int p1, input int p2, input logic [7:0] v, input int ofs);
        int a;
        int b;
        int d;
        a = (ofs >= 0) ? p1 : p2;      // primeiro
        b = (ofs >= 0) ? p2 : p1;
        d = (ofs >= 0) ? ofs : -ofs;
        if (d == 0) begin
            send_tc_two(p1, p2, v);
        end else begin
            @(posedge clk_sys); #2;
            n_tc[a] = v; n_tick[a] = 1'b1;
            for (int c = 1; c <= d; c++) begin
                @(posedge clk_sys); #2;
                n_tick[a] = 1'b0;
                if (c == d) begin n_tc[b] = v; n_tick[b] = 1'b1; end
            end
            @(posedge clk_sys); #2;
            n_tick[b] = 1'b0;
        end
    endtask

    // par de ticks no nó p com d ciclos entre eles (TC11); d = 1: ciclos seguidos
    task automatic send_tc_pair(input int p, input logic [7:0] v1, input logic [7:0] v2, input int d);
        @(posedge clk_sys); #2;
        n_tc[p]   = v1;
        n_tick[p] = 1'b1;
        for (int c = 1; c <= d; c++) begin
            @(posedge clk_sys); #2;
            if (c == d) begin
                n_tc[p]   = v2;
                n_tick[p] = 1'b1;
            end else begin
                n_tick[p] = 1'b0;
            end
        end
        @(posedge clk_sys); #2;
        n_tick[p] = 1'b0;
    endtask

    // Respostas do RMAP (contadas pelo monitor do nó 1)
    int n_rmap_exp    = 0;
    int n_rmap_ok     = 0;
    int n_rmap_bad    = 0;
    logic [7:0]  rmap_exp_st  = 8'h00;  // status esperado na próxima resposta
    int          rmap_exp_len = 9;      // palavras da resposta: 9 = escrita ou erro, 18 = com dado
    logic [31:0] rmap_rdata   = '0;     // dado da última resposta de 18 palavras

    // TC_EN pela escrita RMAP no 0x107 (byte 0x41C); confere a resposta e o valor no sw_tc_unit
    task automatic set_tc_en(input logic en);
        int bad;
        bad = n_rmap_bad;
        rmap_write_wait(32'h107 << 2, 32'(en), $sformatf("TC_EN = %b", en));
        if (n_rmap_bad != bad || dut.u_tc.tc_en_i !== en)
            fail($sformatf("TC_EN = %b pelo RMAP: %0d resposta(s) com erro, tc_en_i=%b",
                           en, n_rmap_bad - bad, dut.u_tc.tc_en_i));
    endtask

    function automatic int tc_pending();
        int t;
        t = (m_send != '0) ? 1 : 0;
        for (int p = 1; p <= N_PORTS; p++) t += src_q[p].size() + dlv_q[p].size();
        return t;
    endfunction

    // espera tudo chegar e mais SETTLE_QUIET ciclos; flush = 1 (TC11): pendente em 3000 ciclos é perda
    task automatic settle(input bit flush = 1'b0);
        int t;
        int lim;
        lim = flush ? 3000 : SETTLE_TIMEOUT;
        t = 0;
        while (tc_pending() != 0 && t < lim) begin tick(); t++; end
        if (tc_pending() != 0) begin
            for (int p = 1; p <= N_PORTS; p++) begin
                foreach (src_q[p][i]) loss(1, $sformatf("nó %0d -> DUT: 0x%02h não chegou em %0d ciclos", p, src_q[p][i].v, lim));
                foreach (dlv_q[p][i]) loss(3, $sformatf("DUT -> nó %0d: 0x%02h não chegou em %0d ciclos", p, dlv_q[p][i].v, lim));
                src_q[p].delete();
                dlv_q[p].delete();
            end
        end
        tick(SETTLE_QUIET);
    endtask

    task automatic mark();
        for (int p = 1; p <= N_PORTS; p++) rx_mark[p] = rx_log[p].size();
        fwd_mark = n_fwd;
    endtask

    function automatic string rx_since(input int p);
        string s;
        s = "";
        for (int i = rx_mark[p]; i < rx_log[p].size(); i++)
            s = (s == "") ? $sformatf("%02h", rx_log[p][i]) : $sformatf("%s %02h", s, rx_log[p][i]);
        return (s == "") ? "-" : s;
    endfunction

    // desde o mark: nós de mask receberam só v, uma vez; os outros, nada; um repasse (nenhum se mask = 0)
    function automatic bit fwd_ok(input logic [7:0] v, input logic [N_PORTS:1] mask, output string msg);
        bit ok;
        int nf;
        ok = 1;
        nf = n_fwd - fwd_mark;
        msg = "";
        for (int p = 1; p <= N_PORTS; p++) begin
            int n;
            n = rx_log[p].size() - rx_mark[p];
            if (mask[p]) begin
                if (n != 1 || rx_log[p][rx_mark[p]] != v) ok = 0;
            end else begin
                if (n != 0) ok = 0;
            end
            msg = $sformatf("%snó%0d=[%s] ", msg, p, rx_since(p));
        end
        if (nf != ((mask != '0) ? 1 : 0)) ok = 0;
        msg = $sformatf("%s| %0d repasse(s), tc_reg=%0d", msg, nf, dut.tc_reg);
        return ok;
    endfunction

    // manda v pelo nó src, espera, confere os destinos e o tc_reg
    task automatic tc_case(input string name, input int src, input logic [7:0] v,
                           input logic [N_PORTS:1] mask, input int exp_reg);
        string msg;
        bit ok;
        mark();
        send_tc(src, v);
        settle();
        ok = fwd_ok(v, mask, msg);
        ok = ok && (int'(dut.tc_reg) == exp_reg);
        pass_fail(name, ok, $sformatf("nó %0d manda 0x%02h; esperado em {%s}, tc_reg=%0d: %s",
                                      src, v, mask_str(mask), exp_reg, msg));
    endtask

    // Pacotes (TC10 e respostas do RMAP): placar por par origem/destino
    int exp_seq [1:N_PORTS][1:N_PORTS][$];   // [origem][destino]: seq esperados, em ordem
    int exp_len [1:N_PORTS][1:N_PORTS][$];   // bytes de carga
    bit exp_eep [1:N_PORTS][1:N_PORTS][$];   // termina com EEP
    int next_seq [1:N_PORTS][1:N_PORTS];

    int n_sent_routed = 0;
    int n_recv_ok     = 0;
    int n_lost        = 0;
    int n_bad         = 0;     // inesperado, duplicado, fora de ordem ou misturado
    int n_pauses      = 0;
    bit traffic_on    = 0;     // TC10 em andamento
    bit traffic_stop  = 0;     // nós param de mandar pacotes
    bit sender_done [1:N_PORTS];

    logic [8:0] cur_pkt [1:N_PORTS][$];      // pacote em recepção em cada nó

    function automatic logic [7:0] pbyte(input int s, input int d, input int seq, input int k);
        return 8'((s * 37 + d * 11 + seq * 7 + k * 13 + k * k) ^ (seq >> 3));
    endfunction

    // palavra na tx_fifo do nó p; wr fica em 1 entre chamadas seguidas (1 por ciclo), send_idle solta
    task automatic send_word(input int p, input logic [8:0] w);
        int to;
        to = 0;
        @(negedge clk_sys);
        while ((!n_link_run[p] || n_tx_full[p]) && to < SEND_TIMEOUT) begin
            n_tx_wr[p] = 1'b0;
            @(negedge clk_sys);
            to++;
        end
        if (to >= SEND_TIMEOUT) begin
            n_tx_wr[p] = 1'b0;
            fail($sformatf("nó %0d: tx_fifo do nó travada por %0d ciclos (link_run=%b full=%b)",
                           p, to, n_link_run[p], n_tx_full[p]));
        end else begin
            n_tx_wdata[p] = w;
            n_tx_wr[p]    = 1'b1;
        end
    endtask

    task automatic send_idle(input int p, input int cycles = 1);
        @(negedge clk_sys);
        n_tx_wr[p] = 1'b0;
        if (cycles > 1) repeat (cycles - 1) @(negedge clk_sys);
    endtask

    // RMAP (formato do tb_sw_top): escrita pela porta 1, resposta pelo lógico 0x20
    function automatic logic [7:0] calc_crc8(input logic [7:0] seed, input logic [7:0] data);
        logic [7:0] c;
        c = seed ^ data;
        for (int j = 0; j < 8; j++) begin
            if (c[7]) c = (c << 1) ^ 8'h07;
            else      c = c << 1;
        end
        return c;
    endfunction

    logic [15:0] rmap_tid = 16'h0100;

    localparam logic [7:0] RMAP_WRITE = 8'b01_1110_01;   // verifica, responde, incrementa
    localparam logic [7:0] RMAP_READ  = 8'b01_0010_01;   // uma palavra
    localparam logic [7:0] RMAP_RMW   = 8'b01_0111_01;   // dado + máscara

    // Comando RMAP e espera da resposta; o status e o tamanho são conferidos no check_packet
    task automatic rmap_cmd_wait(input logic [7:0] instr, input logic [31:0] address, input logic [31:0] value,
                                 input logic [31:0] mask, input logic [7:0] st, input string what);
        logic [7:0] hb [0:19];
        logic [7:0] crc;
        logic [7:0] b;
        logic [63:0] data;
        int n_data;
        int n_before;
        int t;
        n_before     = n_rmap_ok + n_rmap_bad;
        rmap_exp_st  = st;
        rmap_exp_len = (instr == RMAP_WRITE || st != 8'h00) ? 9 : 18;
        rmap_rdata   = 32'hBAD0_BAD0;        // sem resposta com dado, a comparação falha
        data   = {value, mask};
        n_data = (instr == RMAP_READ) ? 0 : (instr == RMAP_RMW) ? 8 : 4;
        hb[0]  = 8'h00;              // caminho: porta 0 (apagado pelo roteador)
        hb[1]  = 8'hFE;              // lógico do alvo
        hb[2]  = 8'h01;              // protocolo RMAP
        hb[3]  = instr;              // 4 bytes de caminho de resposta
        hb[4]  = 8'hAA;              // chave
        hb[5]  = 8'h00; hb[6] = 8'h00; hb[7] = 8'h00; hb[8] = 8'h01;
        hb[9]  = 8'h20;              // lógico do iniciador
        hb[10] = rmap_tid[15:8];
        hb[11] = rmap_tid[7:0];
        hb[12] = 8'h00;              // endereço estendido
        hb[13] = address[31:24]; hb[14] = address[23:16]; hb[15] = address[15:8]; hb[16] = address[7:0];
        hb[17] = 8'h00; hb[18] = 8'h00; hb[19] = (instr == RMAP_RMW) ? 8'h08 : 8'h04;
        rmap_tid++;
        n_rmap_exp++;
        crc = 8'h00;
        for (int i = 0; i < 20; i++) begin
            send_word(1, {1'b0, hb[i]});
            crc = calc_crc8(crc, hb[i]);
        end
        send_word(1, {1'b0, crc});
        if (n_data > 0) begin
            crc = 8'h00;
            for (int i = 0; i < n_data; i++) begin
                b = data[(7 - i)*8 +: 8];
                send_word(1, {1'b0, b});
                crc = calc_crc8(crc, b);
            end
            send_word(1, {1'b0, crc});
        end
        send_word(1, spw_pkg::CONST_EOP);
        send_idle(1);
        t = 0;
        while ((n_rmap_ok + n_rmap_bad) == n_before && t < 100000) begin tick(); t++; end
        if (t >= 100000) fail($sformatf("RMAP sem resposta: %s", what));
    endtask

    task automatic rmap_write_wait(input logic [31:0] address, input logic [31:0] value, input string what);
        rmap_cmd_wait(RMAP_WRITE, address, value, '0, 8'h00, what);
    endtask

    // Lê a palavra a (endereço de palavra) e compara com o esperado
    task automatic check_reg(input string name, input logic [8:0] a, input logic [31:0] e);
        int bad;
        bad = n_rmap_bad;
        rmap_cmd_wait(RMAP_READ, 32'(a) << 2, '0, '0, 8'h00, name);
        pass_fail(name, rmap_rdata == e && n_rmap_bad == bad,
                  $sformatf("0x%03h = %08h (esperado %08h)", a, rmap_rdata, e));
    endtask

    function automatic void check_packet(input int p);
        int  n;
        int  src;
        int  seq;
        int  plen;
        bit  eep;
        bit  ok;
        int  k;
        int  q;
        string why;

        n = cur_pkt[p].size();

        // resposta do RMAP: lógico 0x20 + protocolo 0x01 (o tráfego só usa caminho)
        if (p == 1 && n >= 2 && cur_pkt[p][0] == 9'h020 && cur_pkt[p][1] == 9'h001) begin
            if (n == rmap_exp_len && cur_pkt[p][3] == {1'b0, rmap_exp_st} && cur_pkt[p][n - 1] == spw_pkg::CONST_EOP) begin
                if (n == 18) rmap_rdata = {cur_pkt[p][12][7:0], cur_pkt[p][13][7:0], cur_pkt[p][14][7:0], cur_pkt[p][15][7:0]};
                n_rmap_ok++;
            end else begin
                n_rmap_bad++;
                fail($sformatf("nó 1: resposta do RMAP inesperada (%0d palavras, status=%03h; esperado %0d, %03h)", n,
                               (n > 3) ? cur_pkt[p][3] : 9'h1FF, rmap_exp_len, rmap_exp_st));
            end
            return;
        end

        if (!traffic_on) begin
            n_bad++;
            fail($sformatf("nó %0d: pacote de %0d palavras fora do TC10 (primeira %03h)", p, n, cur_pkt[p][0]));
            return;
        end
        if (n < 4) begin
            n_bad++;
            fail($sformatf("nó %0d: pacote curto demais (%0d palavras, primeira %03h)", p, n, cur_pkt[p][0]));
            return;
        end

        src = int'(cur_pkt[p][0][7:0]);
        seq = int'({cur_pkt[p][2][7:0], cur_pkt[p][1][7:0]});
        if (src < 1 || src > N_PORTS || cur_pkt[p][0][8]) begin
            n_bad++;
            fail($sformatf("nó %0d: origem inválida %03h (pacote misturado?)", p, cur_pkt[p][0]));
            return;
        end

        q = exp_seq[src][p].size();
        // procura o seq na fila do par; os anteriores a ele se perderam
        k = -1;
        for (int i = 0; i < q; i++) if (exp_seq[src][p][i] == seq) begin k = i; break; end
        if (k < 0) begin
            n_bad++;
            fail($sformatf("par %0d->%0d: seq %0d inesperado (duplicado ou fora de ordem; próximo esperado %0d)",
                           src, p, seq, (q > 0) ? exp_seq[src][p][0] : -1));
            return;
        end
        if (k > 0) begin
            n_lost += k;
            fail($sformatf("par %0d->%0d: %0d pacote(s) perdido(s) antes do seq %0d", src, p, k, seq));
            repeat (k) begin
                void'(exp_seq[src][p].pop_front());
                void'(exp_len[src][p].pop_front());
                void'(exp_eep[src][p].pop_front());
            end
        end
        void'(exp_seq[src][p].pop_front());
        plen = exp_len[src][p].pop_front();
        eep  = exp_eep[src][p].pop_front();

        ok  = 1;
        why = "";
        if (n != 3 + plen + 1) begin
            ok = 0; why = $sformatf("tamanho %0d, esperado %0d", n, 3 + plen + 1);
        end else begin
            for (int i = 0; i < plen; i++) begin
                if (cur_pkt[p][3 + i] != {1'b0, pbyte(src, p, seq, i)}) begin
                    ok = 0; why = $sformatf("carga[%0d] = %03h, esperado %03h", i,
                                            cur_pkt[p][3 + i], {1'b0, pbyte(src, p, seq, i)});
                    break;
                end
            end
            if (ok && cur_pkt[p][n - 1] != (eep ? spw_pkg::CONST_EEP : spw_pkg::CONST_EOP)) begin
                ok = 0; why = $sformatf("fim %03h, esperado %s", cur_pkt[p][n - 1], eep ? "EEP" : "EOP");
            end
        end
        if (ok) n_recv_ok++;
        else begin
            n_bad++;
            fail($sformatf("par %0d->%0d seq %0d: conteúdo errado (%s)", src, p, seq, why));
        end
    endfunction

    // leitor de cada nó, com pausas aleatórias no TC10 (contrapressão)
    int pause_cnt [1:N_PORTS];

    for (genvar p = 1; p <= N_PORTS; p++) begin : g_rx
        initial begin
            n_rx_rd[p]   = 1'b0;
            pause_cnt[p] = 0;
            forever begin
                @(negedge clk_sys);
                n_rx_rd[p] = 1'b0;
                if (pause_cnt[p] > 0) begin
                    pause_cnt[p]--;
                end else if (rst_sys_n && n_rx_valid[p]) begin
                    n_rx_rd[p] = 1'b1;
                    cur_pkt[p].push_back(n_rx_data[p]);
                    if (n_rx_data[p][8]) begin
                        check_packet(p);
                        cur_pkt[p].delete();
                    end
                    if (cfg_bp && traffic_on && $urandom_range(0, 999) < 4) begin
                        pause_cnt[p] = $urandom_range(20, 1500);
                        n_pauses++;
                    end
                end
            end
        end
    end

    task automatic send_packet(input int p, input int dst, input int plen, input bit eep);
        int seq;
        seq = next_seq[p][dst];
        next_seq[p][dst]++;
        exp_seq[p][dst].push_back(seq);       // antes de mandar: o placar pode receber logo
        exp_len[p][dst].push_back(plen);
        exp_eep[p][dst].push_back(eep);
        n_sent_routed++;
        send_word(p, {1'b0, 8'(dst)});
        send_word(p, {1'b0, 8'(p)});
        send_word(p, {1'b0, 8'(seq)});
        send_word(p, {1'b0, 8'(seq >> 8)});
        for (int i = 0; i < plen; i++) begin
            send_word(p, {1'b0, pbyte(p, dst, seq, i)});
            if ($urandom_range(0, 99) == 0) send_idle(p, $urandom_range(1, 30));   // buraco no meio
        end
        send_word(p, eep ? spw_pkg::CONST_EEP : spw_pkg::CONST_EOP);
    endtask

    // TC10: cada nó manda pacotes aleatórios por caminho até traffic_stop
    for (genvar p = 1; p <= N_PORTS; p++) begin : g_tx
        initial begin
            n_tx_wr[p]     = 1'b0;
            n_tx_wdata[p]  = '0;
            sender_done[p] = 1'b0;
            wait (traffic_on);
            while (!traffic_stop) begin
                int plen;
                plen = ($urandom_range(0, 7) == 0) ? $urandom_range(60, 200) : $urandom_range(0, 40);
                send_packet(p, $urandom_range(1, N_PORTS), plen, $urandom_range(0, 9) == 0);
                if ($urandom_range(0, 1) == 0) send_idle(p, $urandom_range(1, 150));
            end
            send_idle(p);
            sender_done[p] = 1'b1;
        end
    end

    function automatic int pending_total();
        int t;
        t = 0;
        for (int s = 1; s <= N_PORTS; s++)
            for (int d = 1; d <= N_PORTS; d++) t += exp_seq[s][d].size();
        return t;
    endfunction

    // Sequência de testes
    int exp_reg;                        // tc_reg esperado pelos casos (regras, não o modelo)

    function automatic logic [7:0] nxt(input logic [1:0] flags);
        return {flags, 6'(exp_reg + 1)};
    endfunction

    // TC9: pa e pb mandam o próximo valor; vence quem chega antes ao sw_tc_unit (empate: menor porta)
    task automatic tc9_trial(input string name, input int pa, input int pb, input int ofs,
                             output bit ok, output bit same);
        int ca;
        int cb;
        int lo;
        int w;
        string mm;
        logic [7:0] v;
        v = nxt(2'b00);
        got_cyc[pa] = -1;
        got_cyc[pb] = -1;
        mark();
        send_tc_two_ofs(pa, pb, v, ofs);
        settle();
        ca   = got_cyc[pa];
        cb   = got_cyc[pb];
        lo   = (pa < pb) ? pa : pb;
        same = (ca == cb) && (ca >= 0);
        if (same)         w = lo;
        else if (ca < 0)  w = pb;
        else if (cb < 0)  w = pa;
        else              w = (ca < cb) ? pa : pb;
        ok   = fwd_ok(v, ALL_PORTS & ~port_bit(w), mm) && ca >= 0 && cb >= 0 && dut.tc_reg == v[5:0];
        if (!ok) fail($sformatf("%s: 0x%02h, o_tick porta %0d no ciclo %0d, porta %0d no ciclo %0d: %s",
                                name, v, pa, ca, pb, cb, mm));
        $display("MEDIDA %s (nós %0d e %0d, %0d deslocado %0d ciclos): o_tick no DUT porta %0d ciclo %0d, porta %0d ciclo %0d (%s), repasse da porta %0d",
                 name, pa, pb, pb, ofs, pa, ca, pb, cb,
                 same ? "mesmo ciclo" : $sformatf("%0d ciclo(s) de diferença", (ca > cb) ? ca - cb : cb - ca), w);
        exp_reg = int'(v[5:0]);
    endtask

    // TC11: perdas por distância
    localparam int N_D11 = 7;
    int d11      [0:N_D11-1];
    int d11_exp  [0:N_D11-1];           // entregas esperadas (pares x 2 x destinos)
    int d11_got  [0:N_D11-1];           // entregas que chegaram
    int d11_loss [0:N_D11-1][0:3];      // perdas por ponto

    initial begin
        int t;
        bit all_ok;
        bit ok;
        string msg;
        int n_ok;
        int n_same;
        bit same;
        logic [7:0] v;
        logic [N_PORTS:1] m;

        if (!$value$plusargs("RUN_DIV=%d", cfg_run_div)) cfg_run_div = 1;
        if (!$value$plusargs("TC9_N=%d", cfg_tc9_n)) cfg_tc9_n = 10;
        if (!$value$plusargs("TC10_N=%d", cfg_tc10_n)) cfg_tc10_n = 30;
        if (!$value$plusargs("TC10_PERIOD=%d", cfg_tc10_period)) cfg_tc10_period = 2000;
        if (!$value$plusargs("TC11_PAIRS=%d", cfg_tc11_pairs)) cfg_tc11_pairs = 5;
        cfg_bp = !$test$plusargs("NOBP");
        if (!$value$plusargs("verilator+seed+%d", seed_shown)) seed_shown = -1;
        if ($test$plusargs("WAVES")) begin
            $dumpfile("waves/tb_sw_top_tc.fst");
            $dumpvars(0, tb_sw_top_tc);
        end
        $display("tb_sw_top_tc: semente=%0d RUN_DIV=%0d TC9_N=%0d TC10_N=%0d TC10_PERIOD=%0d TC11_PAIRS=%0d contrapressão=%0d",
                 seed_shown, cfg_run_div, cfg_tc9_n, cfg_tc10_n, cfg_tc10_period, cfg_tc11_pairs, cfg_bp);

        loss_name[0] = "slot do nó cheio";
        loss_name[1] = "nó -> DUT";
        loss_name[2] = "slot do DUT cheio";
        loss_name[3] = "DUT -> nó";
        for (int i = 0; i < 4; i++) loss_cnt[i] = 0;
        for (int b = 0; b < 2; b++) for (int g = 0; g < 2; g++) begin
            lat_n[b][g] = 0; lat_sum[b][g] = 0; lat_max[b][g] = 0; lat_min[b][g] = 1 << 30;
        end
        for (int s = 1; s <= N_PORTS; s++) for (int d = 1; d <= N_PORTS; d++) next_seq[s][d] = 0;
        for (int p = 1; p <= N_PORTS; p++) begin n_tc[p] = '0; got_cyc[p] = -1; rx_mark[p] = 0; end
        d11[0] = 1; d11[1] = 2; d11[2] = 5; d11[3] = 10; d11[4] = 20; d11[5] = 50; d11[6] = 100;

        rst_sys_n    = 1'b0;
        rst_tx_n     = 1'b0;
        n_tick       = '0;
        n_link_dis   = '0;
        n_link_start = 1'b0;
        ext_run_div  = 7'(cfg_run_div);

        tick(10);
        rst_sys_n    = 1'b1;
        rst_tx_n     = 1'b1;
        n_link_start = 1'b1;

        // links em Run
        t = 0;
        while (t < 20000) begin
            all_ok = 1;
            for (int p = 1; p <= N_PORTS; p++) if (n_link_run[p] !== 1'b1 || dut.link_run[p] !== 1'b1) all_ok = 0;
            if (all_ok) break;
            tick();
            t++;
        end
        pass_fail("Links 1..N em Run", all_ok, $sformatf("%0d ciclos", t));

        // configuração pelo RMAP: lógico 0x20 (caminho da resposta) e velocidade das portas do DUT
        // RUN_DIV só é aceito com o link fora de Run: a porta 1 (caminho do RMAP) fica no reset, 10 Mb/s
        begin
            bit    ok_b;
            string msg_b;
            rmap_write_wait(32'h20 << 2, 32'd1, "tabela[0x20] = 1");

            // porta 1 em Run: RUN_DIV = 9 (start, auto) é ignorado
            rmap_write_wait(32'h1 << 2, (32'd9 << 4) | 32'h6, "porta 1: RUN_DIV=9 em Run");
            tick(200);
            pass_fail("RUN_DIV ignorado com o link em Run", dut.u_mem.run_divs[1] == 7'd19 && dut.link_run[1] === 1'b1,
                      $sformatf("porta 1: RUN_DIV=%0d (esperado 19), link_run=%b", dut.u_mem.run_divs[1], dut.link_run[1]));

            // portas 2..N: LINK_DISABLE = 1 com os mesmos campos, espera sair de Run; depois RUN_DIV novo e religa
            ok_b  = 1;
            msg_b = "";
            for (int p = 2; p <= N_PORTS; p++) begin
                int t_dn;
                int t_up;
                rmap_write_wait(32'(p) << 2, (32'(dut.u_mem.run_divs[p]) << 4) | 32'h7,
                                $sformatf("porta %0d: LINK_DISABLE=1", p));
                t_dn = 0;
                while (dut.link_run[p] !== 1'b0 && t_dn < 20000) begin tick(); t_dn++; end
                rmap_write_wait(32'(p) << 2, (32'(cfg_run_div) << 4) | 32'h6,
                                $sformatf("porta %0d: RUN_DIV=%0d", p, cfg_run_div));
                t_up = 0;
                while ((dut.link_run[p] !== 1'b1 || n_link_run[p] !== 1'b1) && t_up < 50000) begin tick(); t_up++; end
                if (t_dn >= 20000 || dut.u_mem.run_divs[p] != 7'(cfg_run_div) ||
                    dut.link_run[p] !== 1'b1 || n_link_run[p] !== 1'b1) ok_b = 0;
                msg_b = $sformatf("%s porta %0d: RUN_DIV=%0d, fora de Run %0d e de volta em Run %0d ciclos depois da resposta;",
                                  msg_b, p, dut.u_mem.run_divs[p], t_dn, t_up);
            end
            pass_fail("RUN_DIV aceito fora de Run e portas 2..N de volta a Run", ok_b, msg_b);
        end
        tick(200);
        pass_fail("Configuração pelo RMAP", n_rmap_ok == n_rmap_exp && n_rmap_bad == 0,
                  $sformatf("%0d de %0d respostas OK", n_rmap_ok, n_rmap_exp));
        pass_fail("Nenhum time-code antes do TC1", n_tc_in == 0 && n_fwd == 0 && dut.tc_reg == 6'd0,
                  $sformatf("%0d o_tick no DUT, %0d repasses, tc_reg=%0d", n_tc_in, n_fwd, dut.tc_reg));

        // TC1: repasse básico
        $display("--- TC1 repasse básico ---");
        exp_reg = 0;
        tc_case("TC1 repasse básico", 1, 8'd1, ALL_PORTS & ~port_bit(1), 1);
        exp_reg = 1;

        // TC2: 2..63, 0, 1 vindos do nó 1 (volta 63 -> 0)
        $display("--- TC2 sequência 2..63, 0, 1 ---");
        n_ok = 0;
        msg  = "";
        for (int i = 0; i < 64; i++) begin
            string mm;
            v = 8'((exp_reg + 1) % 64);
            mark();
            send_tc(1, v);
            settle();
            ok = fwd_ok(v, ALL_PORTS & ~port_bit(1), mm) && dut.tc_reg == v[5:0];
            if (ok) n_ok++;
            else if (msg == "") msg = $sformatf(" (primeiro errado 0x%02h: %s)", v, mm);
            exp_reg = int'(v[5:0]);
        end
        pass_fail("TC2 sequência 2..63, 0, 1", n_ok == 64 && exp_reg == 1,
                  $sformatf("%0d de 64 repassados para 2,3,4 uma vez cada, tc_reg=%0d%s", n_ok, dut.tc_reg, msg));

        // TC3: fora de sequência não repassa, mas atualiza o tc_reg
        $display("--- TC3 fora de sequência ---");
        tc_case("TC3 fora de sequência (10 com tc_reg=1)", 1, 8'd10, '0, 10);
        tc_case("TC3 seguinte (11)", 1, 8'd11, ALL_PORTS & ~port_bit(1), 11);
        exp_reg = 11;

        // TC4: repetido
        $display("--- TC4 valor repetido ---");
        tc_case("TC4 repetido (11 de novo)", 1, 8'd11, '0, 11);

        // TC5: flags 01, 10, 11 com o valor seguinte não repassam nem mudam o tc_reg; depois 00 repassa
        $display("--- TC5 flags ---");
        for (int f = 1; f < 4; f++) begin
            v = nxt(2'(f));
            tc_case($sformatf("TC5 flags %02b: ignorado, tc_reg mantido", 2'(f)), 1, v, '0, exp_reg);
        end
        v = nxt(2'b00);
        tc_case("TC5 flags 00 com o mesmo valor: repassa", 1, v, ALL_PORTS & ~port_bit(1), int'(v[5:0]));
        exp_reg = int'(v[5:0]);

        // TC6: TC_EN (0x107) = 0 não repassa, mas atualiza o tc_reg; reset é 1 (TC1--TC5 repassaram sem escrita)
        $display("--- TC6 TC_EN ---");
        pass_fail("TC6 TC_EN = 1 depois do reset", dut.u_tc.tc_en_i === 1'b1 && n_fwd > 0,
                  $sformatf("tc_en_i=%b, %0d repasses sem escrever no 0x107", dut.u_tc.tc_en_i, n_fwd));
        set_tc_en(1'b0);
        v = nxt(2'b00);
        tc_case("TC6 TC_EN=0: não repassa, tc_reg atualiza", 1, v, '0, int'(v[5:0]));
        exp_reg = int'(v[5:0]);
        v = nxt(2'b00);
        tc_case("TC6 TC_EN=0: segundo valor também não", 1, v, '0, int'(v[5:0]));
        exp_reg = int'(v[5:0]);
        set_tc_en(1'b1);
        v = nxt(2'b00);
        tc_case("TC6 TC_EN religado: repassa", 1, v, ALL_PORTS & ~port_bit(1), int'(v[5:0]));
        exp_reg = int'(v[5:0]);

        // TC7: porta 3 caída pelo link_disable do nó 3
        $display("--- TC7 porta caída ---");
        n_link_dis[3] = 1'b1;
        t = 0;
        while (dut.link_run[3] !== 1'b0 && t < 20000) begin tick(); t++; end
        pass_fail("TC7 porta 3 do DUT sai de Run", dut.link_run[3] === 1'b0, $sformatf("%0d ciclos", t));
        tick(50);
        v = nxt(2'b00);
        tc_case("TC7 porta 3 caída: chega só a 2 e 4", 1, v, port_bit(2) | port_bit(4), int'(v[5:0]));
        exp_reg = int'(v[5:0]);
        n_link_dis[3] = 1'b0;
        t = 0;
        while ((dut.link_run[3] !== 1'b1 || n_link_run[3] !== 1'b1) && t < 50000) begin tick(); t++; end
        pass_fail("TC7 porta 3 volta a Run", dut.link_run[3] === 1'b1 && n_link_run[3] === 1'b1,
                  $sformatf("%0d ciclos", t));
        tick(50);
        v = nxt(2'b00);
        tc_case("TC7 porta 3 religada: volta a receber", 1, v, ALL_PORTS & ~port_bit(1), int'(v[5:0]));
        exp_reg = int'(v[5:0]);

        // TC8: o nó 2 passa a ser o mestre
        $display("--- TC8 troca de mestre ---");
        for (int i = 0; i < 3; i++) begin
            v = nxt(2'b00);
            tc_case($sformatf("TC8 mestre no nó 2 (%0d de 3)", i + 1), 2, v, ALL_PORTS & ~port_bit(2), int'(v[5:0]));
            exp_reg = int'(v[5:0]);
        end

        // TC9: nós 1 e 3 mandam o mesmo próximo valor na mesma borda
        $display("--- TC9 dois ao mesmo tempo ---");
        n_ok   = 0;
        n_same = 0;
        for (int i = 0; i < cfg_tc9_n; i++) begin
            tick($urandom_range(0, 40));       // muda a fase entre os relógios de bit dos nós
            tc9_trial($sformatf("TC9 tentativa %0d", i), 1, 3, 0, ok, same);
            n_ok   += int'(ok);
            n_same += int'(same);
        end
        pass_fail("TC9 dois ao mesmo tempo: um repasse, da porta que chegou primeiro (menor no empate)",
                  n_ok == cfg_tc9_n,
                  $sformatf("%0d de %0d tentativas certas; %0d no mesmo ciclo, %0d em ciclos diferentes",
                            n_ok, cfg_tc9_n, n_same, cfg_tc9_n - n_same));

        // TC9b: no TC9 os o_tick nunca empatam (fase de caractere fixa): todos os pares, deslocados -4--+4
        $display("--- TC9b empate no mesmo ciclo (todos os pares, segundo nó deslocado de -4 a +4) ---");
        n_ok   = 0;
        n_same = 0;
        t      = 0;
        for (int pa = 1; pa < N_PORTS; pa++) begin
            for (int pb = pa + 1; pb <= N_PORTS; pb++) begin
                for (int o = -4; o <= 4; o++) begin
                    tick($urandom_range(0, 40));
                    tc9_trial($sformatf("TC9b tentativa %0d", t), pa, pb, o, ok, same);
                    n_ok   += int'(ok);
                    n_same += int'(same);
                    t++;
                end
            end
        end
        pass_fail("TC9b deslocado: um repasse, da porta que chegou primeiro (menor no empate)", n_ok == t,
                  $sformatf("%0d de %0d tentativas certas", n_ok, t));
        pass_fail("TC9b cobertura: empate no mesmo ciclo (menor porta vence)", n_same > 0,
                  $sformatf("%0d de %0d tentativas com os dois o_tick no mesmo ciclo", n_same, t));

        // TC10: time-codes periódicos do nó 2 com os 4 nós mandando pacotes
        $display("--- TC10 com tráfego: %0d time-codes, 1 a cada %0d ciclos ---", cfg_tc10_n, cfg_tc10_period);
        mark();
        tc10_on    = 1;
        traffic_on = 1;
        begin
            logic [7:0] sent10 [$];
            int pos;
            int t0;
            tick(500);
            t0 = n_fwd;
            for (int i = 0; i < cfg_tc10_n; i++) begin
                v = nxt(2'b00);
                sent10.push_back(v);
                send_tc(2, v);
                exp_reg = int'(v[5:0]);
                tick(cfg_tc10_period - 2);
            end
            settle();
            traffic_stop = 1;
            // espera os nós pararem e o placar de pacotes esvaziar
            t = 0;
            forever begin
                all_ok = (pending_total() == 0);
                for (int p = 1; p <= N_PORTS; p++) if (!sender_done[p]) all_ok = 0;
                if (all_ok || t > DRAIN_TIMEOUT) break;
                tick();
                t++;
            end
            tick(2000);
            tc10_on = 0;
            all_ok = (n_fwd - t0 == cfg_tc10_n);
            msg = "";
            for (int p = 1; p <= N_PORTS; p++) begin
                pos = rx_mark[p];
                if (p == 2) begin
                    if (rx_log[p].size() != rx_mark[p]) all_ok = 0;
                end else begin
                    if (rx_log[p].size() - rx_mark[p] != cfg_tc10_n) all_ok = 0;
                    else for (int i = 0; i < cfg_tc10_n; i++) if (rx_log[p][pos + i] != sent10[i]) all_ok = 0;
                end
                msg = $sformatf("%snó%0d=%0d ", msg, p, rx_log[p].size() - rx_mark[p]);
            end
            pass_fail("TC10 todos os time-codes chegam com tráfego (em ordem, uma vez, nos nós 1,3,4)", all_ok,
                      $sformatf("%0d mandados, %0d repasses; recebidos %s", cfg_tc10_n, n_fwd - t0, msg));
        end
        pass_fail("TC10 pacotes: nenhum perdido, duplicado ou misturado",
                  n_sent_routed > 0 && pending_total() == 0 && n_lost == 0 && n_bad == 0,
                  $sformatf("%0d enviados, %0d recebidos certos, %0d pendentes, %0d perdidos, %0d ruins, %0d pausas de leitura",
                            n_sent_routed, n_recv_ok, pending_total(), n_lost, n_bad, n_pauses));

        // TC11: pares encostados (informativo)
        $display("--- TC11 pares encostados (informativo), %0d pares por distância ---", cfg_tc11_pairs);
        tc11_on = 1;
        for (int di = 0; di < N_D11; di++) begin
            int lb [0:3];
            for (int k = 0; k < 4; k++) lb[k] = loss_cnt[k];
            d11_exp[di] = 0;
            d11_got[di] = 0;
            for (int i = 0; i < cfg_tc11_pairs; i++) begin
                logic [7:0] v1;
                logic [7:0] v2;
                v1 = {2'b00, 6'(m_reg + 6'd1)};     // perdas mudam o tc_reg: parte do valor atual
                v2 = {2'b00, 6'(m_reg + 6'd2)};
                mark();
                send_tc_pair(2, v1, v2, d11[di]);
                settle(1'b1);
                d11_exp[di] += 2 * (N_PORTS - 1);
                for (int p = 1; p <= N_PORTS; p++) begin
                    int c1;
                    int c2;
                    c1 = 0;
                    c2 = 0;
                    for (int k = rx_mark[p]; k < rx_log[p].size(); k++) begin
                        if (rx_log[p][k] == v1) c1++;
                        else if (rx_log[p][k] == v2) c2++;
                        else fail($sformatf("TC11 d=%0d: nó %0d recebeu 0x%02h (par 0x%02h/0x%02h)", d11[di], p, rx_log[p][k], v1, v2));
                    end
                    if (c1 > 1 || c2 > 1) fail($sformatf("TC11 d=%0d: nó %0d recebeu duplicado (%0d x 0x%02h, %0d x 0x%02h)",
                                                         d11[di], p, c1, v1, c2, v2));
                    if (p == 2 && (c1 + c2) != 0) fail($sformatf("TC11 d=%0d: nó de origem recebeu o próprio time-code", d11[di]));
                    if (p != 2) d11_got[di] += c1 + c2;
                end
            end
            for (int k = 0; k < 4; k++) d11_loss[di][k] = loss_cnt[k] - lb[k];
        end
        tc11_on = 0;
        exp_reg = int'(dut.tc_reg);

        // TC12: registradores do roteador lidos pelo RMAP
        $display("--- TC12 registradores do roteador ---");
        begin
            logic [8:0]  ro   [5];
            logic [31:0] ro_e [5];      // valor esperado dos só-leitura
            int          bad;

            check_reg("TC12 NETWORK_DISCOVERY: tipo 0x01 e N_PORTS", 9'h100, 32'h0000_0104);
            check_reg("TC12 ROUTER_IDENTITY", 9'h101, 32'h5357_0100);
            check_reg("TC12 ERROR_ACTIVE (fase 4 pendente)", 9'h103, 32'h0);
            check_reg("TC12 DEVICE_MANUFACTURER_ID", 9'h105, 32'h0);
            check_reg("TC12 TIME_CODE_ENABLE", 9'h107, 32'h1);
            check_reg("TC12 DESTINATION_KEY", 9'h109, 32'hAA);

            // 0x104 acompanha o tc_reg: válido, salto, flags != 00 e TC_EN = 0
            v = nxt(2'b00);
            tc_case("TC12 time-code válido", 1, v, ALL_PORTS & ~port_bit(1), int'(v[5:0]));
            exp_reg = int'(v[5:0]);
            check_reg("TC12 TIME_CODE depois do válido", 9'h104, 32'(exp_reg));
            v = {2'b00, 6'(exp_reg + 4)};
            tc_case("TC12 salto de 4", 1, v, '0, int'(v[5:0]));
            exp_reg = int'(v[5:0]);
            check_reg("TC12 TIME_CODE depois do salto", 9'h104, 32'(exp_reg));
            v = nxt(2'b01);
            tc_case("TC12 flags 01", 1, v, '0, exp_reg);
            check_reg("TC12 TIME_CODE mantido com flags 01", 9'h104, 32'(exp_reg));
            set_tc_en(1'b0);
            v = nxt(2'b00);
            tc_case("TC12 TC_EN=0", 1, v, '0, int'(v[5:0]));
            exp_reg = int'(v[5:0]);
            check_reg("TC12 TIME_CODE atualiza com TC_EN=0", 9'h104, 32'(exp_reg));
            set_tc_en(1'b1);

            // escrita e RMW nos só-leitura: status 10 e valor mantido
            ro   = '{9'h100, 9'h101, 9'h103, 9'h104, 9'h105};
            ro_e = '{32'h0000_0104, 32'h5357_0100, 32'h0, 32'(exp_reg), 32'h0};
            foreach (ro[i]) begin
                bad = n_rmap_bad;
                rmap_cmd_wait(RMAP_WRITE, 32'(ro[i]) << 2, 32'hDEAD_BEEF, '0, 8'h0A, "escrita em só-leitura");
                rmap_cmd_wait(RMAP_RMW, 32'(ro[i]) << 2, 32'hDEAD_BEEF, '1, 8'h0A, "RMW em só-leitura");
                pass_fail($sformatf("TC12 escrita e RMW em 0x%03h: status 10", ro[i]), n_rmap_bad == bad,
                          $sformatf("%0d resposta(s) erradas", n_rmap_bad - bad));
                check_reg("TC12 só-leitura mantido", ro[i], ro_e[i]);
            end

            // gravável: o RMW devolve o valor antigo e só muda os bits da máscara
            rmap_write_wait(32'h106 << 2, 32'hA5A5_1234, "GENERAL_PURPOSE");
            rmap_cmd_wait(RMAP_RMW, 32'h106 << 2, 32'hFFFF_00FF, 32'h0000_FFFF, 8'h00, "RMW no GENERAL_PURPOSE");
            pass_fail("TC12 RMW em 0x106 devolve o valor antigo", rmap_rdata == 32'hA5A5_1234, $sformatf("%08h", rmap_rdata));
            check_reg("TC12 GENERAL_PURPOSE depois do RMW", 9'h106, 32'hA5A5_00FF);
            pass_fail("TC12 respostas do RMAP", n_rmap_ok == n_rmap_exp && n_rmap_bad == 0,
                      $sformatf("%0d de %0d certas", n_rmap_ok, n_rmap_exp));
        end

        // fim: nada pendente, nada espúrio
        settle();
        $display("--- fim do estímulo ---");
        pass_fail("Monitores: nenhum time-code espúrio, duplicado ou com valor trocado", n_spur == 0,
                  $sformatf("%0d ticks mandados, %0d o_tick no DUT, %0d repasses, %0d recebidos certos",
                            n_tc_sent, n_tc_in, n_fwd, n_dlv));
        pass_fail("Monitores: nada pendente no fim", tc_pending() == 0, $sformatf("%0d pendentes", tc_pending()));

        // medidas
        // por destino e o total de cada condição
        for (int b = 0; b < 2; b++) begin
            int     n, mn, mx;
            longint s;
            n = 0; s = 0; mn = 1 << 30; mx = 0;
            for (int g = 0; g < 3; g++) begin
                if (g < 2) begin
                    n = lat_n[b][g]; s = lat_sum[b][g]; mn = lat_min[b][g]; mx = lat_max[b][g];
                end else begin
                    n = lat_n[b][0] + lat_n[b][1]; s = lat_sum[b][0] + lat_sum[b][1];
                    mn = (lat_min[b][0] < lat_min[b][1]) ? lat_min[b][0] : lat_min[b][1];
                    mx = (lat_max[b][0] > lat_max[b][1]) ? lat_max[b][0] : lat_max[b][1];
                end
                $display("MEDIDA latência %s, %s: %0d entregas, mínima %0d, média %.1f, máxima %0d ciclos de clk_sys (%0d ns máx.)",
                         (b == 0) ? "sem tráfego (TC1--TC9)" : "com tráfego (TC10)",
                         (g == 0) ? "destino nó 1  " : (g == 1) ? "destino nós 2+" : "total         ",
                         n, (n > 0) ? mn : 0, (n > 0) ? real'(s) / real'(n) : 0.0, mx, mx * 20);
            end
        end
        begin
            int  dmin;
            bit  clean;
            dmin  = -1;
            clean = 1;
            $display("MEDIDA TC11: distância | entregas esperadas | chegaram | perdas (slot nó / nó->DUT / slot DUT / DUT->nó)");
            // de cima para baixo: para na primeira distância com perda
            for (int di = N_D11 - 1; di >= 0; di--) begin
                if (d11_got[di] != d11_exp[di]) clean = 0;
                if (clean) dmin = d11[di];
            end
            for (int di = 0; di < N_D11; di++)
                $display("MEDIDA TC11: d=%3d ciclos | %3d | %3d | %0d / %0d / %0d / %0d", d11[di], d11_exp[di], d11_got[di],
                         d11_loss[di][0], d11_loss[di][1], d11_loss[di][2], d11_loss[di][3]);
            if (dmin >= 0) $display("MEDIDA TC11: menor distância sem perda (e sem perda acima dela): %0d ciclos", dmin);
            else           $display("MEDIDA TC11: houve perda até na maior distância (%0d ciclos)", d11[N_D11 - 1]);
        end

        $display("--------------------------------------------");
        $display("RESUMO: %0d PASS, %0d FAIL", n_pass, n_fail);
        if (n_fail == 0) $display("*** PASS ***");
        else             $display("*** FAIL (%0d erros totais) ***", n_fail);
        $finish;
    end

    // Timeout global
    initial begin
        #100ms;
        $error("[FAIL] Timeout global da simulação");
        $fatal(1, "Timeout global da simulação");
    end

endmodule
