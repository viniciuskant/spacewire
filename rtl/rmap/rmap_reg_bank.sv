module rmap_reg_bank (
    output logic [31:0] rdata,
    input logic [31:0] wdata,
    input logic [8:0] waddr,
    input logic [8:0] raddr,
    input logic wclken, 
    input logic wclk,
    input logic rclken,
    input logic rclk
);
    logic [31:0] mem [0:511];

    //Antes era:
    //assign rdata = mem[raddr];
    //FIX: a sram entrega o dado com 1 ciclo de atraso, e aqui tentava pegar na hora 
    always_ff @(posedge rclk) if (rclken) rdata <= mem[raddr];

    always_ff @(posedge wclk) begin
        if (wclken) 
            mem[waddr] <= wdata;
    end

endmodule