// Árbitro de saída round-robin pelo truque da subtração: x & (~x + 1) isola o menor pedido em one-hot.
//
// Área esperada ~N por árbitro: dois incrementadores de N+1 bits (cadeia de carry), um terceiro na máscara
// e um codificador one-hot -> binário de ORs. Mesmo ciclo a ciclo do sw_out_arb.
//
//   exemplo N = 4, last_q = 2:  mask = ~((00100 << 1) - 1) = 11000
//     req = 10110 -> masked = 10000 -> pick = 10000 -> ganha 4
//     req = 00110 -> masked = 00000 -> pick = req & (~req + 1) = 00010 -> ganha 1
module sw_out_arb_sub #(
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

    // regs
    logic          busy_q;
    logic [PW-1:0] last_q;   // último atendido (0--N)/ com busy_q é o próprio dono

    // last_q decodificado, usado na máscara e no gnt_o
    logic [W-1:0] last_hot;

    always_comb begin
        for (int i = 0; i < W; i++) begin
            last_hot[i] = (last_q == PW'(unsigned'(i)));
        end
    end

    // round-robin
    logic [W-1:0]  below;    // (last_hot << 1) - 1: bits 0--last_q ligados (last_q = N: estoura, todos)
    logic [W-1:0]  mask;     // bit i = 1 se i > last_q
    logic [W-1:0]  masked;   // pedidos depois de last_q
    logic [W-1:0]  pick_m;   // menor bit de masked (one-hot)
    logic [W-1:0]  pick_a;   // menor bit de req_i (one-hot)
    logic [W-1:0]  pick;     // vencedor (one-hot)
    logic [PW-1:0] winner;   // vencedor em binário

    assign below  = {last_hot[W-2:0], 1'b0} - 1'b1;
    assign mask   = ~below;
    assign masked = req_i & mask;
    assign pick_m = masked & (~masked + 1'b1);
    assign pick_a = req_i & (~req_i + 1'b1);
    assign pick   = (|masked) ? pick_m : pick_a;

    // one-hot -> binário: bit b do índice = OR das entradas com o bit b ligado
    always_comb begin
        winner = '0;
        for (int i = 0; i < W; i++) begin
            if (pick[i]) winner = winner | PW'(unsigned'(i));
        end
    end

    // concessão: last_q não muda com a saída ocupada, então não precisa de registrador de dono
    assign gnt_o   = last_hot & {W{busy_q}};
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
