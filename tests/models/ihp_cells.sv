// Simulation models of the IHP standard cells instantiated in the RTL.
// Simulation only: DC reads rtl/ and maps these to the real library cells.

// 2-input XOR (rx_ds_fe clock recovery)
module EO2JIX1 (
    input  A,
    input  B,
    output Q
);
    assign Q = A ^ B;
endmodule

// buffer (rx_ds_fe recovered clock)
module BUFJIX4 (
    input  A,
    output Q
);
    assign Q = A;
endmodule
