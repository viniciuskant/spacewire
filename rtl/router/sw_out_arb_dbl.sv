// Árbitro de saída round-robin por pedidos duplicados: {req, req} com a cópia de baixo mascarada e um só codificador de prioridade.
//
// Área esperada ~N por árbitro: um codificador de 2(N+1) bits, uma comparação por bit na máscara e
// uma subtração no fim, no lugar do laço com % do sw_out_arb. Mesmo ciclo a ciclo do sw_out_arb.
//
//   exemplo N = 4, last_q = 2:  dreq = {req, req & 11000}
//     req = 00011 -> dreq = 00011_00000 -> menor bit 5 -> 5 - 5 = ganha 0
module sw_out_arb_dbl #(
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
    localparam int PW = $clog2(W);           // bits para n de porta
    localparam int DW = $clog2(2 * W);       // bits para índice em {req, req}

    // regs
    logic          busy_q;
    logic [PW-1:0] last_q;   // último atendido (0--N)/ com busy_q é o próprio dono

    // round-robin
    logic [W-1:0]   mask;    // bit i = 1 se i > last_q
    logic [2*W-1:0] dreq;    // cópia de cima inteira, de baixo só depois de last_q
    logic [DW-1:0]  didx;    // menor bit de dreq (0--2N+1)
    logic [PW-1:0]  winner;  // didx reduzido para 0--N

    always_comb begin
        for (int i = 0; i < W; i++) begin
            mask[i] = (PW'(unsigned'(i)) > last_q);
        end
    end

    assign dreq = {req_i, req_i & mask};

    // codificador de prioridade: de cima para baixo, o menor índice fica por último e vence
    always_comb begin
        didx = '0;
        for (int i = 2 * W - 1; i >= 0; i--) begin
            if (dreq[i]) didx = DW'(unsigned'(i));
        end
    end

    // cópia de cima: deu a volta, tira W
    assign winner = (didx >= DW'(W)) ? PW'(didx - DW'(W)) : PW'(didx);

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
