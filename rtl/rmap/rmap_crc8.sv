module rmap_crc8 (
    input logic clk,
    input logic [7:0] crc_in,
    input logic [7:0] data_in,
    output logic [7:0] crc_out,
    input valid
);
    logic [7:0] x;

    always_comb begin    // FIX: tentando ajeitar o problema com o !clk, tirei "if (valid && !clk) begin", parecia pegar bit adiantado
            // [RMAP] CRC-8 (x^8 + x^2 + x + 1), bits taken LSB first: CRC(0x01) = 0x91
            x = crc_in ^ data_in;
            crc_out[0] = x[0] ^ x[1] ^ x[2];
            crc_out[1] = x[1] ^ x[2] ^ x[3];
            crc_out[2] = x[2] ^ x[3] ^ x[4];
            crc_out[3] = x[3] ^ x[4] ^ x[5];
            crc_out[4] = x[0] ^ x[4] ^ x[5] ^ x[6];
            crc_out[5] = x[1] ^ x[5] ^ x[6] ^ x[7];
            crc_out[6] = x[1] ^ x[6] ^ x[7];
            crc_out[7] = x[0] ^ x[1] ^ x[7];
    end

endmodule