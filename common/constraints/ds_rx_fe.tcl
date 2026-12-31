namespace eval ds_rx_fe {
    variable XOR_INST u_xor
    variable DLY_INST u_dly
    variable MUX_INST u_clk_mux
    variable BUF_INST u_buf
    variable XOR_OUT Q
    variable DLY_OUT Q
    variable MUX_OUT Q
    variable BUF_OUT Q
    variable D_POS d_pos_reg
    variable D_NEG d_neg_reg

    # build normalized module paths
    proc paths {fe} {
        set fe [string trimright $fe /] ;# normalizes module path
        set pfx [expr {$fe eq "" ? "" : "$fe/"}] ;# handles standalone mode
        return [list $fe $pfx]
    }
    # constraint the Data-strobe RX front-end
    # `fe`: front-end instance
    # `dport`: D input port (pad)
    # `sport`: S input port (pad)
    proc constraints {fe dport sport} {
        global spw_clocks::T_RX_CLK

        variable XOR_INST; variable XOR_OUT
        variable BUF_INST; variable BUF_OUT
        variable D_POS; variable D_NEG

        lassign [paths $fe] fe pfx

        # clock-path jitter in ns
        set jitter 0.10

        # skew values taken from standard example
        set partner_tx_skew 1.234 ;# link partner output D/S skew
        set cable_skew 0.5 ;# 5m cable at 0.1ns/m
        set cable_jitter 0.5 ;# 5m cable at 0.1ns/m
        set skew [expr $partner_tx_skew + $cable_skew + $cable_jitter]
        set clk [expr {$fe eq "" ? "rx_clk" : "rx_clk_[string map {/ _} $fe]"}]

        # Five conditions need to be met in the clock recovery.
        # With:
        # d = Delay from the D pin to the capture flop's D input
        # L_D = Delay from the D pin through the XOR and buffer to the flop's CK pin
        # L_S = Same, for the S pin
        # T_bit = period between data bits

        # We have:
        # 1. d + t_setup < L_D
        #  = D races its own clock edge (setup check)
        # 2. max(L_D, L_S) + t_hold < d + T_bit − skew
        #  = the next bit must not overtake the capture (hold check)
        # 3. d + t_setup < L_S + T_bit − skew
        #  = setup on edges caused by S (default setup across edges)
        # 4. t_cq + t_path + t_setup < T_bit − skew − Δ_local
        #  = q_neg → data_pair, half cycle (default fall → rise)
        # 5. T_bit − skew − DCD >= t_mpw
        #  = minimum pulse width of rx_clk (DCD = duty-cycle distortion in the clock path), min pulse width check
        # `fe` = "" when the front-end is the synthesis top (standalone), otherwise its
        # instance path, e.g. "g_codec[1].u_codec/u_rx/u_fe".

        # The clock starts at the BUF output: the capture flops sit on that net inside
        # the FE, so a clock on the FE's o_rx_clk port would not reach them.
        create_clock -name $clk -period $T_RX_CLK [get_pins ${pfx}${BUF_INST}/${BUF_OUT}]

        # pad -> XOR -> DLY1 -> test clock MUX -> BUF output (estimates). The first
        # estimates (0.30/0.45) predate the MUX; the DLY1JIX1 datasheet delay is added
        # on top (fast 0.31, slow 0.75). Measure the cells with report_delay_calculation
        # on u_xor, u_dly, u_clk_mux (IN0 -> Q) and u_buf: -early from the fast corner
        # (it sets the condition 1 margin), -late from the slow one.
        set_clock_latency -source -early 0.61 [get_clocks $clk]
        set_clock_latency -source -late  1.20 [get_clocks $clk]

        # same edge: jitter only. Condition 1 is a same-edge check (the edge that carries the
        # data also clocks it), so the link skew must not be added here. Rise to rise could
        # shrink by the skew on internal paths, but they have a whole 10 ns period.
        set_clock_uncertainty $jitter [get_clocks $clk]

        # rise<->fall: half-period shrinks by link skew (conditions 2, 3, 4)
        foreach chk {-setup -hold} {
        set_clock_uncertainty $chk [expr $jitter+$skew] -rise_from $clk -fall_to $clk
        set_clock_uncertainty $chk [expr $jitter+$skew] -fall_from $clk -rise_to $clk
        }

        # ---------- D is launched by the bit event, on both edges ----------
        set_input_delay 0 -clock $clk -source_latency_included -network_latency_included [get_ports $dport]
        set_input_delay 0 -clock $clk -clock_fall -add_delay -source_latency_included -network_latency_included [get_ports $dport]

        # ---------- condition 1: same-edge (zero-cycle) capture ----------
        set_multicycle_path 0 -setup -rise_from [get_clocks $clk] -to [get_cells ${pfx}${D_POS}]
        set_multicycle_path 0 -setup -fall_from [get_clocks $clk] -to [get_cells ${pfx}${D_NEG}]
        # cross-edge pairs stay at default: they ARE conditions 2 and 3. No false paths.

        # ---------- condition 5: pulse width including link skew ----------
        # DC checks the library min pulse width against the half-period already reduced by
        # the clock uncertainty, so no extra constraint needed here.

        # ---------- environment: standalone only ----------
        if {$fe eq ""} {
            set_driving_cell -lib_cell BUFJIX1 [get_ports [list $dport $sport]]
            set_output_delay -clock $clk [expr 0.5*$T_RX_CLK] [get_ports o_pair*]
            set_load 0.01 [all_outputs]
        }

        return $clk
    }

    # Directives for Design Compiler
    proc impl {fe} {
        variable XOR_INST; variable XOR_OUT;
        variable DLY_INST; variable DLY_OUT;
        variable MUX_INST; variable MUX_OUT;
        variable BUF_INST;
        lassign [paths $fe] fe pfx

        # Don't touch the XOR, delay, test clock MUX and BUF cells, nor the nets between
        # them: their delays are the RX clock source latency
        set_dont_touch [get_cells [list ${pfx}${XOR_INST} ${pfx}${DLY_INST} ${pfx}${MUX_INST} ${pfx}${BUF_INST}]]
        set_dont_touch [get_nets -of_objects [get_pins ${pfx}${XOR_INST}/$XOR_OUT]]
        set_dont_touch [get_nets -of_objects [get_pins ${pfx}${DLY_INST}/$DLY_OUT]]
        set_dont_touch [get_nets -of_objects [get_pins ${pfx}${MUX_INST}/$MUX_OUT]]

        if {$fe ne ""} {
            set_ungroup [get_cells $fe] false
            set_boundary_optimization [get_cells $fe] false
        }
    }
}