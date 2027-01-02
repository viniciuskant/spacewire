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

// delay cell (rx_ds_fe recovered clock delay); zero delay in simulation
module DLY1JIX1 (
    input  A,
    output Q
);
    assign Q = A;
endmodule

// 2-input mux (rx_ds_fe test clock select): S = 0 picks IN0
module MU2JIX1 (
    input  IN0,
    input  IN1,
    input  S,
    output Q
);
    assign Q = S ? IN1 : IN0;
endmodule

// buffer (rx_ds_fe recovered clock)
module BUFJIX4 (
    input  A,
    output Q
);
    assign Q = A;
endmodule
