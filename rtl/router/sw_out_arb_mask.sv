// Árbitro de saída com round-robin por máscara: mesmas portas e mesmo ciclo a ciclo do sw_out_arb.
//
// Ordem de busca: last+1, ..., N, 0, ..., last. Os pedidos depois de last_q têm preferência;
// sem nenhum, vale o menor índice de todos (deu a volta).
//
//   exemplo N = 4, last_q = 2:  mask = 11000
//     req = 10011 -> req_m = 10000 -> ganha 4
//     req = 00011 -> req_m = 00000 -> ganha 0
module sw_out_arb_mask #(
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

    localparam int PW = $clog2(N_PORTS + 1); // bits para n de porta

    // regs
    logic          busy_q;
    logic [PW-1:0] last_q;   // último atendido (0--N)/ com busy_q é o próprio dono

    // last_q decodificado, usado na máscara e no gnt_o
    logic [N_PORTS:0] last_hot;

    always_comb begin
        for (int i = 0; i <= N_PORTS; i++) begin
            last_hot[i] = (last_q == PW'(unsigned'(i)));
        end
    end

    // round-robin
    logic [N_PORTS:0] mask;    // termômetro: bit i = 1 se i > last_q
    logic             passed;  // last_q está abaixo do índice olhado = 1
    logic [N_PORTS:0] req_m;   // pedidos depois de last_q
    logic [PW-1:0]    win_m;   // menor índice de req_m
    logic [PW-1:0]    win_a;   // menor índice de req_i
    logic [PW-1:0]    winner;  // primeiro pedido depois de last_q

    // sobe acumulando "last_q já passou": 1 porta por entrada, sem comparador
    always_comb begin
        passed = 1'b0;
        for (int i = 0; i <= N_PORTS; i++) begin
            mask[i] = passed;
            passed  = passed | last_hot[i];
        end
    end

    assign req_m = req_i & mask;

    // codificadores de prioridade: de cima para baixo, o menor índice fica por último e vence
    always_comb begin
        win_m = '0;
        win_a = '0;
        for (int i = N_PORTS; i >= 0; i--) begin
            if (req_m[i]) win_m = PW'(unsigned'(i));
            if (req_i[i]) win_a = PW'(unsigned'(i));
        end
    end

    assign winner = (|req_m) ? win_m : win_a;

    // concessão: last_q não muda com a saída ocupada, então não precisa de registrador de dono
    assign gnt_o   = last_hot & {(N_PORTS+1){busy_q}};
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
