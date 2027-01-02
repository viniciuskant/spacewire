set _here [file dirname [file normalize [info script]]]
source [file join $_here ds_rx_fe.tcl]
source [file join $_here cdc.tcl]

namespace eval spw_codec {

    # build normalized module paths
    proc paths {codec} {
        set codec [string trimright $codec /] ;# normalizes module path
        set pfx [expr {$codec eq "" ? "" : "$codec/"}] ;# handles standalone mode
        return [list $codec $pfx]
    }

    proc impl {codec} {
        lassign [paths $codec] codec pfx
        # Keep the CDC primitives as separate hierarchy (the constraints and CDC
        # reviews find them by name) and never merge their flops.
        set CDC_DESIGNS [get_designs -quiet {sync_2ff* async_fifo* sync_gray*}]
        set_ungroup $CDC_DESIGNS false
        set_register_merging $CDC_DESIGNS false

        ds_rx_fe::impl ${pfx}u_rx/u_fe

        set rx_cdc ${pfx}u_rx/u_cdc
        cdc::each gray_impl     sync_gray  $rx_cdc
        cdc::each sync_2ff_impl sync_2ff   $rx_cdc
        cdc::each afifo_impl    async_fifo $rx_cdc

        set tx_cdc ${pfx}u_tx/u_cdc
        cdc::each sync_2ff_impl sync_2ff   $tx_cdc
        cdc::each afifo_impl    async_fifo $tx_cdc


        ## TODO removi essa linha, pq ela impede o mapeamento, apenas para carater de
        # teste coloquei ela no script compile.tcl diretamete
        # set_dont_touch [get_cells ${pfx}u_rx/rx_rstn_func_reg*]
    }

    # Codec constraints:
    # `codec`: codec instance name
    # `sys_clk`: system clock name
    # `tx_clk`: TX clock name
    # `din_port`: D input port (pad) for this instance
    # `sin_port`: S input port (pad) for this instance
    # `dout_port`: D output port (pad) for this instance
    # `sout_port`: S output port (pad) for this instance
    proc constraints {codec sys_clk tx_clk din_port sin_port dout_port sout_port} {
        global spw_clocks::T_SYS_CLK
        global spw_clocks::T_TX_CLK
        global spw_clocks::T_RX_CLK

        lassign [paths $codec] codec pfx

        set rx_clk [ds_rx_fe::constraints ${pfx}u_rx/u_fe $din_port $sin_port]
        set_clock_groups -asynchronous -group [get_clocks $tx_clk] -group [get_clocks $rx_clk]


        # CDC: RX -> System
        set rx_cdc ${pfx}u_rx/u_cdc
        cdc::each gray     sync_gray   $rx_cdc $T_RX_CLK $T_SYS_CLK
        cdc::each sync_2ff sync_2ff    $rx_cdc $T_RX_CLK $T_SYS_CLK
        cdc::each afifo    async_fifo $rx_cdc $T_RX_CLK $T_SYS_CLK $sys_clk

        # CDC: System -> TX
        set tx_cdc ${pfx}u_tx/u_cdc
        cdc::each sync_2ff sync_2ff   $tx_cdc $T_SYS_CLK $T_TX_CLK
        cdc::each afifo    async_fifo $tx_cdc $T_SYS_CLK $T_TX_CLK $tx_clk

        # Line ports: top-level pads in both modes
        set_driving_cell -lib_cell BUFJIX1 [get_ports [list $din_port $sin_port]]

        # D/S skew: both pads must change within [t_min, t_max] after the clk_tx edge,
        # so |skew(D,S)| <= t_max - t_min. The clk_tx uncertainty narrows the window that
        # is checked to [t_min + 0.05, t_max - 0.20]. Values from the post-synthesis
        # clk -> pad arrivals (ideal clock): move them later by the clock tree latency after CTS.
        # t_max: the output flop alone takes 0.49 ns (slow corner), so the checked window is
        # [0.15, 0.60] ns. The 0.7 ns skew bound stays below the 1.234 ns allowed for the
        # partner's transmitter (partner_tx_skew in ds_rx_fe.tcl).
        set t_max 0.8   ;# latest clk -> pad arrival (setup side)
        set t_min 0.1   ;# earliest clk -> pad arrival (hold side)
        set ds_out [get_ports [list $dout_port $sout_port]]
        set_output_delay -max [expr {$T_TX_CLK - $t_max}] -clock $tx_clk $ds_out
        set_output_delay -min [expr {-$t_min}]            -clock $tx_clk $ds_out
        set_load 0.01 $ds_out

        # if the codec is the top level
        if {$codec eq ""} {
            # ports not timed against clk_sys
            set NOT_SYS_IN [get_ports {i_sys_clk i_tx_clk i_tx_rstn i_D i_S i_run_div* i_test_mode i_test_clk}]

            set SYS_IN  [remove_from_collection [all_inputs]  $NOT_SYS_IN]
            set SYS_OUT [remove_from_collection [all_outputs] [get_ports [list $dout_port $sout_port]]]

            # Host-side ports: assume 30 % of the cycle is used outside the codec
            set_input_delay  [expr {0.3 * $T_SYS_CLK}] -clock $sys_clk $SYS_IN
            set_output_delay [expr {0.3 * $T_SYS_CLK}] -clock $sys_clk $SYS_OUT

            # Synchronized TX reset arrives from a flop on clk_tx (reset_sync at the top)
            set_input_delay  [expr {0.3 * $T_TX_CLK}]  -clock $tx_clk  [get_ports i_tx_rstn]

            set_load 0.01 [all_outputs]

            # Scan test clock, as in top.tcl. Both modes are timed here; compile.tcl
            # sets i_test_mode=0 by case analysis for the functional reports.
            # The clock mux in rx_ds_fe selects test_clk or rx_clk, never both.
            create_clock -name test_clk -period 100 [get_ports i_test_clk]
            set_clock_groups -physically_exclusive -group [get_clocks test_clk] -group [get_clocks $rx_clk]
            set_clock_groups -asynchronous \
                -group [get_clocks test_clk] \
                -group [get_clocks $sys_clk] \
                -group [get_clocks $tx_clk]

            # run_div can't change in Run (mem_router ignores the write) and is only
            # used in Run, so it is stable whenever clk_tx samples it: not synchronized.
            set_false_path -from [get_ports i_run_div*]

            # RX resets: asserted and released asynchronously (if the line is silent we can't synchronize them)
            set_false_path -from [get_ports i_sys_rstn] -to [get_clocks $rx_clk]
            set_false_path -from [get_cells u_rx/rx_rstn_func_reg*] -to [get_clocks $rx_clk]

        } else {

            # run_div can't change in Run (mem_router ignores the write) and is only
            # used in Run, so it is stable whenever clk_tx samples it: not synchronized.
            set_false_path -through [get_pins ${pfx}i_run_div*]

            # RX resets: asserted and released asynchronously (if the line is silent we can't synchronize them)
            set_false_path -through [get_pins ${pfx}i_sys_rstn] -to [get_clocks $rx_clk]
            set_false_path -from [get_cells ${pfx}u_rx/rx_rstn_func_reg*] -to [get_clocks $rx_clk]

        }
    }
}