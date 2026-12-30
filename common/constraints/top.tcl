namespace eval spw_top {

    variable D_IN_PORTS i_D
    variable S_IN_PORTS i_S

    variable D_OUT_PORTS o_D
    variable S_OUT_PORTS o_S

    variable CLK_SYS_PORT clk_sys
    variable CLK_TX_PORT clk_tx
    variable RST_PORT rstn

    variable TEST_MODE_PORT i_test_mode
    variable TEST_CLK_PORT  i_test_clk

    # codec instances directly under the top, ordered by port number
    proc codec_insts {} {
        set l {}
        foreach_in_collection c [get_cells -filter "ref_name =~ codec*" *] {
            set n [get_object_name $c]
            # last number in the name is the generate index: g_codec[1].u_codec, g_codec_1_u_codec, ...
            if {![regexp {(\d+)\D*$} $n -> i]} { error "sw_top: cannot find port index in '$n'" }
            lappend l [list $i $n]
        }
        return [lsort -integer -index 0 $l]
    }

    # Constraints for the design top
    proc constraints {} {
        variable D_IN_PORTS; variable S_IN_PORTS;
        variable D_OUT_PORTS; variable S_OUT_PORTS;
        variable CLK_SYS_PORT; variable CLK_TX_PORT;
        variable RST_PORT;
        variable TEST_MODE_PORT; variable TEST_CLK_PORT;
        global spw_clocks::T_SYS_CLK
        global spw_clocks::T_TX_CLK
        global spw_clocks::T_RX_CLK

        set_false_path -from [get_ports $RST_PORT]

        spw_clocks::create_clocks $CLK_SYS_PORT $CLK_TX_PORT
        cdc::rstsync u_rst_sys $T_SYS_CLK
        cdc::rstsync u_rst_tx $T_TX_CLK

        # Scan test clock. Both modes are timed here; compile.tcl sets
        # i_test_mode=0 by case analysis for the functional reports (and
        # before compile when DFT=0).
        create_clock -name test_clk -period 100 [get_ports $TEST_CLK_PORT]

        foreach entry [codec_insts] {
            lassign $entry i codec
            spw_codec::constraints $codec clk_sys clk_tx ${D_IN_PORTS}\[$i\] ${S_IN_PORTS}\[$i\] ${D_OUT_PORTS}\[$i\] ${S_OUT_PORTS}\[$i\]
        }

        # Functional and test clocks are physically exclusive (clock mux).
        set rx_clks [get_clocks -quiet -filter "name =~ *rx_clk*"]
        if {[sizeof_collection $rx_clks] > 0} {
            set_clock_groups -physically_exclusive \
                -group [get_clocks test_clk] \
                -group $rx_clks
        }

        # test_clk é assíncrono com clk_sys e clk_tx (domínios diferentes, cruzados por CDC)
        set_clock_groups -asynchronous \
            -group [get_clocks test_clk] \
            -group [get_clocks clk_sys] \
            -group [get_clocks clk_tx]

        set NOT_SYS [get_ports [list $CLK_SYS_PORT $CLK_TX_PORT $TEST_MODE_PORT $TEST_CLK_PORT ${D_IN_PORTS}* ${D_OUT_PORTS}* ${S_IN_PORTS}* ${S_OUT_PORTS}*]]

        set SYS_IN [remove_from_collection [all_inputs] $NOT_SYS]
        set SYS_OUT [remove_from_collection [all_outputs] $NOT_SYS]

        if {[sizeof_collection $SYS_IN]} {
            set_input_delay [expr {0.3 * $T_SYS_CLK}] -clock clk_sys $SYS_IN
            set_driving_cell -lib_cell BUFJIX1 $SYS_IN
        }
        if {[sizeof_collection $SYS_OUT]} {
            set_output_delay [expr {0.3 * $T_SYS_CLK}] -clock clk_sys $SYS_OUT
            set_load 0.01 $SYS_OUT
        }

        cdc::check_coverage
    }

    proc impl {} {
        cdc::rstsync_impl u_rst_sys
        cdc::rstsync_impl u_rst_tx

        foreach entry [codec_insts] {
            lassign $entry i codec
            spw_codec::impl $codec
        }

    }

}