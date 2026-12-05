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

    // Memória particionada internamente:
    //   mem_route[0:255] ->  8 bits (endereços 0x000..0x0FF)
    //   mem_data [0:15 ] -> 32 bits (endereços 0x100..0x10F)
    logic [7:0]  mem_route [0:255];
    logic [31:0] mem_data  [0:15];

    // Porta de escrita
    always_ff @(posedge clk) begin
        if (w_en) begin
            if (w_addr[8]) begin
                if (w_addr[7:4] == 4'h0)
                    mem_data[w_addr[3:0]] <= w_data; // O RMAP já impede endereços acima
            end else mem_route[w_addr[7:0]] <= w_data[7:0];
        end
    end


    logic [7:0] route_raddr;
    logic [PW-1:0] rr_ptr_q;

    assign route_raddr = r_en ? r_addr[7:0] : lookup_addr_i[rr_ptr_q - 1];

    logic          pending_valid_q;
    logic [PW-1:0] pending_idx_q;
    logic          pending_addr_valid_q;
    
    // Porta única de leitura: um mux seleciona entre leitura externa (r_addr)
    // e varredura circular. r_en tem prioridade (escolhi isso pq achei mais fácil 
    // que mudar o RMAP e deixar a lógica mais confusa)
    // TODO Porém isso traz um problema, em leituras incrementais, pode ocorrer leituras de mais de 200 posições
    // então ele pararia a resolução por muitos ciclos

    always_ff @(posedge clk) begin
        if (r_en) begin
            if (r_addr[8])
                r_data <= (r_addr[7:4] == 4'h0) ? mem_data[r_addr[3:0]] : 32'h0;
            else
                r_data <= {24'b0, mem_route[route_raddr]};
        end else if (pending_valid_q) begin
            r_data <= {24'b0, mem_route[route_raddr]};
        end
    end


    logic scan_in_range;


    // assign scan_in_range = (lookup_addr_i[rr_ptr_q] >= 8'd32) && (lookup_addr_i[rr_ptr_q] <= 8'd254);
    assign scan_in_range = (|lookup_addr_i[rr_ptr_q][7:5]) && (lookup_addr_i[rr_ptr_q] != 8'hFF);

    logic [N_PORTS:0] lookup_ready;

    always_ff @(posedge clk) begin
        if (!rst_n) lookup_ready_o <= '0; 
        else lookup_ready_o <= lookup_ready;
    end

    always_ff @(posedge clk) begin
        if (pending_valid_q) begin
            lookup_ready <= '0;
            lookup_ready[pending_idx_q] <= 1'b1;

            if (pending_addr_valid_q &&
                r_data[PW] &&
                (r_data[PW-1:0] >= 1) &&
                (r_data[PW-1:0] <= N_PORTS)) begin

                lookup_hit_o[pending_idx_q]  <= 1'b1;
                lookup_port_o[pending_idx_q] <= r_data[PW-1:0];

            end else begin
                lookup_hit_o[pending_idx_q]  <= 1'b0;
                lookup_port_o[pending_idx_q] <= '0;
            end
        end else begin
            lookup_ready <= '0;
        end
    end

    // Controle da varredura circular
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rr_ptr_q             <= '0;
            pending_valid_q      <= 1'b0;
            pending_idx_q        <= '0;
            pending_addr_valid_q <= 1'b0;
        end else begin
            if (!r_en) begin
                pending_valid_q <= lookup_request_i[rr_ptr_q];

                if (lookup_request_i[rr_ptr_q]) begin
                    pending_idx_q        <= rr_ptr_q;
                    pending_addr_valid_q <= scan_in_range;
                end

                if (rr_ptr_q == PW'(N_PORTS))
                    rr_ptr_q <= '0;
                else
                    rr_ptr_q <= rr_ptr_q + 1'b1;
            end else begin
                // Leitura externa ativa: pausa varredura
                pending_valid_q <= 1'b0;
            end
        end
    end

endmodule
