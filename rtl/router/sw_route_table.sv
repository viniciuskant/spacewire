module sw_route_table #(
    parameter int N_PORTS = 4 // portas físicas(2--31)
)(
    input  logic clk,
    input  logic rst_n, // reset(ativo em 0)

    input  logic [N_PORTS:0]        lookup_request_i,
    input  logic [N_PORTS:0][7:0]   lookup_addr_i, // endereço a consultar
    output logic [N_PORTS:0]       lookup_ready_o,
    output logic [N_PORTS:0]       lookup_hit_o, // rota existe(1)
    output logic [N_PORTS:0][$clog2(N_PORTS+1)-1:0] lookup_port_o, // output/0 se não houver rota

    output logic [31:0] r_data,
    input  logic [31:0] w_data,
    input  logic [8:0]  w_addr,
    input  logic [8:0]  r_addr,
    input  logic        w_en,
    input  logic        r_en
);

    localparam int PW = $clog2(N_PORTS + 1);
    localparam logic [8:0] REG_END_ADDR = 9'h10A; // TODO talvez seja necessário mudar isso a depender

    logic [31:0] mem [0:REG_END_ADDR];

    logic [PW-1:0] rr_ptr_q;

    logic [8:0] scan_addr;
    logic       scan_in_range;

    logic       pending_valid_q;
    logic [PW-1:0] pending_idx_q;
    logic       pending_addr_valid_q;

    logic [31:0] sw_rdata_q;

    // Porta única de leitura: um mux seleciona entre leitura externa (r_addr)
    // e varredura circular (scan_addr). r_en tem prioridade (escolhi isso pq achei mais fácil 
    // que mudar o RMAP e deixar a lógica mais confusa)
    // TODO Porém isso traz um problema, em leituras incrementais, pode ocorrer leituras de mais de 200 posições
    // então ele pararia a resolução por muitos ciclos 

    logic [8:0]  mem_raddr;
    logic [31:0] mem_rdata;

    assign scan_addr = {1'b0, lookup_addr_i[rr_ptr_q]};

    assign scan_in_range = (lookup_addr_i[rr_ptr_q] >= 8'd32) && (lookup_addr_i[rr_ptr_q] <= 8'd254);

    // Mux de endereço: prioriza r_en (leitura externa) e pausa a varredura circular
    assign mem_raddr = r_en ? r_addr : (scan_in_range ? scan_addr : 9'd0);
    assign mem_rdata = (mem_raddr < REG_END_ADDR) ? mem[mem_raddr] : '0;

    always_ff @(posedge clk) begin
        if (w_en) begin
            if (w_addr < REG_END_ADDR) mem[w_addr] <= w_data;
        end
    end

    // r_data mantém latência de 1 ciclo: quando r_en=1, mem_raddr = r_addr
    always_ff @(posedge clk) begin
        if (r_en) r_data <= mem_rdata;
    end

    always_ff @(posedge clk) begin
        if (pending_valid_q) begin
            lookup_ready_o <= '0;
            lookup_ready_o[pending_idx_q] <= 1'b1;

            if (pending_addr_valid_q &&
                sw_rdata_q[PW] &&
                (sw_rdata_q[PW-1:0] >= 1) &&
                (sw_rdata_q[PW-1:0] <= N_PORTS)) begin

                lookup_hit_o[pending_idx_q]  <= 1'b1;
                lookup_port_o[pending_idx_q] <= sw_rdata_q[PW-1:0];

            end else begin
                lookup_hit_o[pending_idx_q]  <= 1'b0;
                lookup_port_o[pending_idx_q] <= '0;
            end
        end else begin
            lookup_ready_o <= '0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rr_ptr_q             <= '0;
            pending_valid_q      <= 1'b0;
            pending_idx_q        <= '0;
            pending_addr_valid_q <= 1'b0;
            sw_rdata_q            <= '0;
        end else begin
            if (!r_en) begin
                // Sem leitura externa: continua a varredura circular
                pending_valid_q <= lookup_request_i[rr_ptr_q];

                if (lookup_request_i[rr_ptr_q]) begin
                    pending_idx_q        <= rr_ptr_q;
                    pending_addr_valid_q <= scan_in_range;
                    sw_rdata_q           <= mem_rdata;
                end

                if (rr_ptr_q == PW'(N_PORTS))
                    rr_ptr_q <= '0;
                else
                    rr_ptr_q <= rr_ptr_q + 1'b1;
            end else begin
                // Leitura externa ativa: pausa varredura circular;
                // rr_ptr_q mantido e retomado quando r_en=0
                pending_valid_q <= 1'b0;
            end
        end
    end

endmodule