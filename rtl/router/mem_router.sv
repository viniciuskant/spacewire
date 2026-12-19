// Memory used by RMAP, route table lookup and port configuration.
//
// RMAP word address map:
//   0x000         port 0 (RMAP port): no registers, reads 0
//   0x001--N      port p control/status word, in flip-flops (layout below)
//   N+1--0x01F    reads 0, writes ignored
//   0x020--0x0FE  route table: word[4:0] = output port for logical address a (SRAM rows 0x20--0xFE)
//                              word[8]   = DELETE_HDR, 1 if the logic address packet header must be deleted
//                              word[31]  = VALID bit, 1 if the entry is valid, 0 otherwise
//   0x0FF         reads 0, writes ignored
//   0x100--0x109  router control registers (SRAM rows 0x00--0x09), except:
//   0x100         NETWORK_DISCOVERY: constant, [15:8] 0x01 = router, [4:0] N_PORTS
//   0x101         ROUTER_IDENTITY: constant (parameter)
//   0x103         ERROR_ACTIVE: live, bit p = port p has any of its error bits 20--24 set
//   0x104         TIME_CODE: live, [5:0] time-code register of sw_tc_unit
//   0x105         DEVICE_MANUFACTURER_ID: constant (parameter)
//   0x107         TIME_CODE_ENABLE: [0] TC_EN, in a flip-flop (reset 1), drives the time-code unit
//                 Writes to the constant and live words have no effect (RMAP rejects them
//                 with status 10; the reset sweep's writes are dropped).
//
// SRAM: IHP RM_IHPSG13_2P_256x32 (2 independent ports, 1-cycle read, DOUT holds until next read)
//   port A = RMAP (read/write), port B = lookup (read only)
module mem_router #(
    parameter N_PORTS=4,
    parameter logic [31:0] ROUTER_IDENTITY = {16'h5357, 8'd1, 8'd0}, // DESIGN_ID, VERSION_MAJOR, VERSION_MINOR
    parameter logic [15:0] DEVICE_MANUFACTURER_ID = 16'h0000
) (
    input clk,
    input rstn,

    // RMAP input address already sanitized (only valid addresses)
    input [8:0] rmap_addr,
    input [31:0] rmap_wdata,
    output logic [31:0] rmap_rdata, // 1 cycle after rmap_ren, held until the next rmap_ren


    // mutually exclusive signals. RMAP doesn't read and write at the same time so it's fine.
    input rmap_ren,
    input rmap_wen,

    // lookup_addr must be 32--254 (caller checks the range); data 1 cycle after lookup_ren
    input [7:0] lookup_addr,
    input lookup_ren,
    output logic [31:0] lookup_data, // output port (0 = no route), held until the next lookup_ren

    // port controls
    input  [N_PORTS:1][2:0] link_state,
    input  [N_PORTS:1] link_run,
    input  [N_PORTS:1] link_err_credit, // pulse
    input  [N_PORTS:1] link_err_esc, // pulse
    input  [N_PORTS:1] link_err_parity, // pulse
    input  [N_PORTS:1] link_err_disconnect, // pulse
    input  [N_PORTS:0] route_err, // pulse
    output [N_PORTS:1] link_disable,
    output [N_PORTS:1] link_start,
    output [N_PORTS:1] link_autostart,
    output [N_PORTS:1][6:0] link_run_div,

    // timecode for reading through RMAP
    input [5:0] tc_reg,

    // router controls
    output tc_en
);
localparam int PW = $clog2(N_PORTS + 1);
// since SRAM rows 0-31 are empty (port control registers are in flip-flop memory),
// we'll put the router control registers (0x100-0x109) into SRAM words 0x00-0x09.

wire is_router_ctl = rmap_addr[8];

wire in_port = (rmap_addr <= 9'(N_PORTS));
wire in_table = (rmap_addr >= 9'h020) && (rmap_addr <= 9'h0FE);
wire in_tc_en = (rmap_addr == 9'h107);
// constant and live router registers: not in the SRAM
wire in_const = rmap_addr inside {9'h100, 9'h101, 9'h103, 9'h104, 9'h105};
// TC_EN lives in a flip-flop, so 0x107 is not an SRAM register
wire in_cfg = (rmap_addr >= 9'h100) && (rmap_addr <= 9'h109) && !in_tc_en && !in_const;
wire [PW-1:0] port_index = in_port ? rmap_addr[PW-1:0] : 0;

// port control lives in flip-flops, so the SRAM is only accessed for the
// route table and the router control registers.
wire a_ren = rmap_ren && (in_table || in_cfg);
wire a_wen = rmap_wen && (in_table || in_cfg);

wire [7:0] a_addr = is_router_ctl ? {4'b0, rmap_addr[3:0]} : rmap_addr[7:0];

// route table: only 1--N is a valid output port, everything else is stored as 0
wire [4:0] port = rmap_wdata[4:0];
wire valid = rmap_wdata[31];
// entry is malformed only if VALID with port larger than N_PORTS
wire table_port_bad = valid && (port > 32'(N_PORTS));
// masked write to keep reserved bits as 0
wire [31:0] table_wdata = table_port_bad ? 32'b0 : (rmap_wdata & 32'h8000_011F);
// DESTINATION_KEY (0x109) is [7:0]: the reserved bits are stored as 0, so they
// read 0 and do not take part in RMAP's key check
wire [31:0] cfg_wdata = (rmap_addr == 9'h109) ? {24'h0, rmap_wdata[7:0]} : rmap_wdata;
wire [31:0] a_din = in_table ? table_wdata : cfg_wdata;

localparam LINK_DISABLE = 0;
localparam LINK_START = 1;
localparam AUTO_START = 2;
localparam RUN_DIV_S = 4;
localparam RUN_DIV_E = 10;
localparam LINK_STATE_S = 16;
localparam LINK_STATE_E = 18;
localparam LINK_RUN = 19;
localparam ROUTE_ERR = 20;
localparam ERR_DISCONNECT = 21;
localparam ERR_PARITY = 22;
localparam ERR_ESC = 23;
localparam ERR_CREDIT = 24;
localparam ERR_CLR = 31;

localparam logic [2:0] LINK_ST_RUN = 3'd5; // spw_pkg::LINK_ST_RUN

localparam TC_EN = 0;

localparam logic [31:0] NETWORK_DISCOVERY = {16'h0, 8'h01, 3'b0, 5'(N_PORTS)};

// port register memory layout:
// 0     = LINK_DISABLE - RW
// 1     = LINK_START   - RW
// 2     = AUTO_START   - RW
// 10:4  = RUN_DIV      - RW (write ignored while the link is in Run)
// 18:16 = LINK_STATE   - R
// 19    = LINK_RUN     - R
// 20    = ROUTE_ERR    - R (sticky)
// 21    = ERR_DISCONN  - R (sticky)
// 22    = ERR_PARITY   - R (sticky)
// 23    = ERR_ESC      - R (sticky)
// 24    = ERR_CREDIT   - R (sticky)
// 31    = ERR_CLR      - W (1 clears errors, reads 0)

logic [N_PORTS:1] errs_disconnect;
logic [N_PORTS:1] errs_credit;
logic [N_PORTS:1] errs_parity;
logic [N_PORTS:1] errs_esc;
logic [N_PORTS:0] errs_route;
logic [N_PORTS:1] disables;
logic [N_PORTS:1] starts;
logic [N_PORTS:1] autostarts;
logic [N_PORTS:1][6:0] run_divs;

// ERROR_ACTIVE (0x103): bit p = port p has any of bits 20--24 set; port 0 only has ROUTE_ERR
wire [N_PORTS:0] error_active = {errs_disconnect | errs_parity | errs_esc | errs_credit, 1'b0} | errs_route;

assign link_disable = disables;
assign link_start = starts;
assign link_autostart = autostarts;
assign link_run_div = run_divs;

logic tc_en_r;
assign tc_en = tc_en_r;

logic [N_PORTS:0][31:0] port_word;
always_comb begin
    port_word = '0;
    port_word[0][ROUTE_ERR] = errs_route[0];
    for (int p = 1; p <= N_PORTS; ++p) begin
        port_word[p][LINK_DISABLE] = disables[p];
        port_word[p][LINK_START] = starts[p];
        port_word[p][AUTO_START] = autostarts[p];
        port_word[p][RUN_DIV_E:RUN_DIV_S] = run_divs[p];
        port_word[p][LINK_STATE_E:LINK_STATE_S] = link_state[p];
        port_word[p][LINK_RUN] = link_run[p];
        port_word[p][ROUTE_ERR] = errs_route[p];
        port_word[p][ERR_DISCONNECT] = errs_disconnect[p];
        port_word[p][ERR_PARITY] = errs_parity[p];
        port_word[p][ERR_ESC] = errs_esc[p];
        port_word[p][ERR_CREDIT] = errs_credit[p];
    end
end

wire requested_err_clr = rmap_wen && in_port && rmap_wdata[ERR_CLR];
always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        errs_disconnect <= '0;
        errs_parity <= '0;
        errs_esc <= '0;
        errs_credit <= '0;
        errs_route <= '0;
        tc_en_r <= 1'b1;
        disables <= '0;
        starts <= '1;
        autostarts <= '1;
        for (int i = 1; i <= N_PORTS; ++i) begin
            run_divs[i] <= 7'd19; // 10Mb/s
        end
    end else begin
        if (rmap_wen && in_tc_en)
            tc_en_r <= rmap_wdata[TC_EN];

        for (int i = 1; i <= N_PORTS; ++i) begin
            if (rmap_wen && in_port && (port_index == PW'(i))) begin
                disables[i] <= rmap_wdata[LINK_DISABLE];
                starts[i] <= rmap_wdata[LINK_START];
                autostarts[i] <= rmap_wdata[AUTO_START];
                // run_div crosses into clk_tx unsynchronized (false path): it must
                // not change while the TX counter uses it, which is only in Run.
                if (link_state[i] != LINK_ST_RUN)
                    run_divs[i] <= rmap_wdata[RUN_DIV_E:RUN_DIV_S];
            end
        end

        // an error pulse wins over ERR_CLR in the same cycle (no lost event)
        // port 0 only has route errors
        if (route_err[0])
            errs_route[0] <= 1'b1;
        else if (requested_err_clr && (port_index == 0))
            errs_route[0] <= 1'b0;

        for (int i = 1; i <= N_PORTS; ++i) begin
            if (route_err[i])
                errs_route[i] <= 1'b1;
            else if (requested_err_clr && (port_index == PW'(i)))
                errs_route[i] <= 1'b0;

            if (link_err_disconnect[i])
                errs_disconnect[i] <= 1'b1;
            else if (requested_err_clr && (port_index == PW'(i)))
                errs_disconnect[i] <= 1'b0;

            if (link_err_parity[i])
                errs_parity[i] <= 1'b1;
            else if (requested_err_clr && (port_index == PW'(i)))
                errs_parity[i] <= 1'b0;

            if (link_err_credit[i])
                errs_credit[i] <= 1'b1;
            else if (requested_err_clr && (port_index == PW'(i)))
                errs_credit[i] <= 1'b0;

            if (link_err_esc[i])
                errs_esc[i] <= 1'b1;
            else if (requested_err_clr && (port_index == PW'(i)))
                errs_esc[i] <= 1'b0;
        end
    end
end

// RMAP read: the SRAM output and the flip-flop registers (port words, TC_EN) are
// both registered at the rmap_ren edge, so rmap_rdata holds until the next read.
localparam logic [1:0] SEL_ZERO = 2'd0;
localparam logic [1:0] SEL_FF = 2'd1;
localparam logic [1:0] SEL_SRAM = 2'd2;

logic [1:0] rsel;
logic [31:0] ff_rdata;
logic [31:0] a_dout;

always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        rsel <= SEL_ZERO;
        ff_rdata <= '0;
    end else if (rmap_ren) begin
        rsel <= (in_port || in_tc_en || in_const) ? SEL_FF : (in_table || in_cfg) ? SEL_SRAM : SEL_ZERO;
        case (rmap_addr)
            9'h100:  ff_rdata <= NETWORK_DISCOVERY;
            9'h101:  ff_rdata <= ROUTER_IDENTITY;
            9'h103:  ff_rdata <= 32'(error_active);
            9'h104:  ff_rdata <= 32'(tc_reg);
            9'h105:  ff_rdata <= 32'(DEVICE_MANUFACTURER_ID);
            9'h107:  ff_rdata <= 32'(tc_en_r);
            default: ff_rdata <= port_word[port_index];
        endcase
    end
end

always_comb begin
    case (rsel)
        SEL_FF:   rmap_rdata = ff_rdata;
        SEL_SRAM: rmap_rdata = a_dout;
        default:  rmap_rdata = '0;
    endcase
end

// Lookup read. The SRAM has no conflict handling: a port B read of the row
// port A is writing in the same cycle returns undefined data. In that case
// the written entry is forwarded instead (write-first).
logic collide;
logic [31:0] fwd_entry;
logic [31:0] b_dout;

always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        collide <= 1'b0;
        fwd_entry <= '0;
    end else if (lookup_ren) begin
        collide <= a_wen && in_table && (a_addr == lookup_addr);
        fwd_entry <= table_wdata;
    end
end

assign lookup_data = collide ? 32'(fwd_entry) : b_dout;

RM_IHPSG13_2P_256x32_c2_bm_bist u_sram (
    .A_CLK       (clk),
    .A_MEN       (1'b1),
    .A_WEN       (a_wen),
    .A_REN       (a_ren),
    .A_ADDR      (a_addr),
    .A_DIN       (a_din),
    .A_DLY       (1'b1),
    .A_DOUT      (a_dout),
    .A_BM        ('1),
    .A_BIST_CLK  (1'b0),
    .A_BIST_EN   (1'b0),
    .A_BIST_MEN  (1'b0),
    .A_BIST_WEN  (1'b0),
    .A_BIST_REN  (1'b0),
    .A_BIST_ADDR (8'b0),
    .A_BIST_DIN  (32'b0),
    .A_BIST_BM   (32'b0),
    .B_CLK       (clk),
    .B_MEN       (1'b1),
    .B_WEN       (1'b0),
    .B_REN       (lookup_ren),
    .B_ADDR      (lookup_addr),
    .B_DIN       (32'b0),
    .B_DLY       (1'b1),
    .B_DOUT      (b_dout),
    .B_BM        (32'b0),
    .B_BIST_CLK  (1'b0),
    .B_BIST_EN   (1'b0),
    .B_BIST_MEN  (1'b0),
    .B_BIST_WEN  (1'b0),
    .B_BIST_REN  (1'b0),
    .B_BIST_ADDR (8'b0),
    .B_BIST_DIN  (32'b0),
    .B_BIST_BM   (32'b0)
);


endmodule
