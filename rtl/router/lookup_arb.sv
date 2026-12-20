// Round-robin arbiter for route table lookups.
//
// Inputs 0..N share mem_router port B (one lookup per cycle). Each input holds
// req and addr until its done pulse; the result is valid on the shared port bus
// during that pulse.
//
//   cycle 0: input i granted, addr[i] goes to the SRAM (lookup_ren = 1)
//   cycle 1: done[i] = 1, port = route of addr[i] (0 = no route)
//
// The input in flight is masked in cycle 1, so it is never granted twice even
// though its req is still high in the done cycle.
module lookup_arb #(parameter N_PORTS=4) (
    input clk,
    input rstn,

    // from sw_in_ctrl: hold req and addr until done
    input  [N_PORTS:0] req,
    input  [N_PORTS:0][7:0] addr,
    output logic [N_PORTS:0] done,             // 1 cycle: port is valid for this input
    output [$clog2(N_PORTS+1)-1:0] port,       // shared result, 0 = no route
    output port_valid,
    output delete_hdr,

    // to mem_router port B
    output [7:0] lookup_addr,
    output lookup_ren,
    // verilator lint_off UNUSEDSIGNAL
    input  [31:0] lookup_data                  // only [PW-1:0] is used
    // verilator lint_on UNUSEDSIGNAL
);
localparam int NR = N_PORTS + 1;                // requesters 0..N
localparam int PW = $clog2(N_PORTS + 1);

logic [PW-1:0] last;       // last input granted
logic busy;                // a lookup is in the SRAM
logic [PW-1:0] busy_idx;

// the input in flight still has req high in its done cycle: don't grant it twice
logic [N_PORTS:0] req_m;
always_comb begin
    req_m = req;
    if (busy) req_m[busy_idx] = 1'b0;
end

// round robin: first request after `last`, wrapping around
logic gnt_valid;
logic [PW-1:0] gnt;
always_comb begin
    gnt_valid = 1'b0;
    gnt = '0;
    for (int k = 1; k <= NR; k++) begin
        int i;
        i = int'(last) + k;
        if (i >= NR) i -= NR;
        if (!gnt_valid && req_m[i]) begin
            gnt_valid = 1'b1;
            gnt = PW'(i);
        end
    end
end

assign lookup_ren = gnt_valid;
assign lookup_addr = addr[gnt];

always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        last <= PW'(N_PORTS);   // input 0 first after reset
        busy <= 1'b0;
        busy_idx <= '0;
    end else begin
        busy <= gnt_valid;
        if (gnt_valid) begin
            last <= gnt;
            busy_idx <= gnt;
        end
    end
end

// SRAM data valid one cycle after the grant
always_comb begin
    done = '0;
    if (busy) done[busy_idx] = 1'b1;
end

// only the low PW bits hold the port: mem_router stores table entries as 0 or 1..N
assign port = lookup_data[PW-1:0];
assign port_valid = lookup_data[31];
assign delete_hdr = lookup_data[8];

endmodule
