// Árbitro de saída round-robin por rotação: barrel shifter gira req por last+1, prioridade fixa e soma o deslocamento de volta.
//
// Área esperada ~N log N por árbitro: log2(N+1) estágios de N+1 muxes 2:1, mais um codificador e um somador de log2(N+1) bits.
// Mesmo ciclo a ciclo do sw_out_arb.
//
//   exemplo N = 4, last_q = 2:  s = 3, rot[i] = req[(i + 3) mod 5]
//     req = 00011 -> rot = 01100 -> menor bit 2 -> 2 + 3 = 5 -> 5 - 5 = ganha 0
module sw_out_arb_rot #(
    parameter int N_PORTS = 4                    // portas físicas (2--31)
)(
    input  logic clk,
    input  logic rst_n,                          // reset (0)

    input  logic [N_PORTS:0]               req_i,       // bit i = entrada i pede essa saída
    input  logic                           wr_en_i,     // saída gravou palavra neste ciclo = 1
    input  logic                           wr_marker_i, // palavra gravada é EOP/EEP = 1

    output logic [N_PORTS:0]               gnt_o,       // one-hot: entrada dona
    output logic                           busy_o,
    output logic [$clog2(N_PORTS+1)-1:0]   owner_o      // entrada dona (0--N)/ só vale com busy_o
);

    localparam int W  = N_PORTS + 1;         // entradas
    localparam int PW = $clog2(W);           // bits para n de porta e estágios do barrel shifter

    // resto de 2^k por W, na elaboração: cada estágio gira por uma constante
    function automatic int stage_rot(input int k);
        int r;
        r = 1;
        for (int j = 0; j < k; j++) begin
            r = 2 * r;
            if (r >= W) r = r - W;
        end
        return r;
    endfunction

    // regs
    logic          busy_q;
    logic [PW-1:0] last_q;   // último atendido (0--N)/ com busy_q é o próprio dono

    // round-robin
    logic [PW-1:0] shift;            // last_q + 1, com N + 1 = 0
    logic [W-1:0]  stage [0:PW];     // stage[k] = req girado pelos k bits de baixo de shift
    logic [W-1:0]  rot;              // req girado: bit 0 = entrada last_q + 1
    logic [PW-1:0] pos;              // menor bit de rot
    logic [PW:0]   sum;              // pos + shift (0--2N)
    logic [PW-1:0] winner;           // sum reduzido para 0--N

    assign shift = (last_q == PW'(N_PORTS)) ? '0 : last_q + 1'b1;

    // estágio k gira para a direita por 2^k mod W se shift[k] = 1
    always_comb begin
        int j;
        stage[0] = req_i;
        for (int k = 0; k < PW; k++) begin
            for (int i = 0; i < W; i++) begin
                j = i + stage_rot(k);
                if (j >= W) j = j - W;
                stage[k+1][i] = shift[k] ? stage[k][j] : stage[k][i];
            end
        end
    end

    assign rot = stage[PW];

    // prioridade fixa: de cima para baixo, o menor índice fica por último e vence
    always_comb begin
        pos = '0;
        for (int i = W - 1; i >= 0; i--) begin
            if (rot[i]) pos = PW'(unsigned'(i));
        end
    end

    // soma o deslocamento de volta; passou de N, tira W (sem %)
    assign sum    = {1'b0, pos} + {1'b0, shift};
    assign winner = (sum >= (PW+1)'(W)) ? PW'(sum - (PW+1)'(W)) : PW'(sum);

    // concessão: last_q não muda com a saída ocupada, então não precisa de registrador de dono
    always_comb begin
        for (int i = 0; i < W; i++) begin
            gnt_o[i] = busy_q && (last_q == PW'(unsigned'(i)));
        end
    end

    assign busy_o  = busy_q;
    assign owner_o = last_q & {PW{busy_q}};

    // soltar
    logic owner_req;   // dono ainda pede = 1
    logic release_w;   // soltar neste ciclo = 1

    assign owner_req = |(req_i & gnt_o);
    assign release_w = busy_q && ((wr_en_i && wr_marker_i) || !owner_req);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_q <= 1'b0;
            last_q <= PW'(N_PORTS);   // 1a busca começa na porta 0
        end else if (busy_q) begin
            if (release_w) busy_q <= 1'b0;
        end else if (|req_i) begin    // escolher
            busy_q <= 1'b1;
            last_q <= winner;
        end
    end

endmodule
