
namespace eval spw_top {

    variable N_PORTS 4
    variable D_IN_PORTS spw_d_i
    variable S_IN_PORTS spw_s_i

    variable D_OUT_PORTS spw_d_o
    variable S_OUT_PORTS spw_s_o

    variable CLK_SYS_PORT clk_sys
    variable CLK_TX_PORT clk_tx

    # codec instances directly under the top, ordered by port number
    proc codec_insts {} {
        set l {}
        foreach_in_collection c [get_cells -filter "ref_name =~ codec*" *] {
            set n [get_object_name $c]
            # last number in the name is the generate index: g_codec[1].u_codec, g_codec_1_u_codec, ...
            if {![regexp {(\d+)\D*$} $n -> i]} { error "spw_top: cannot find port index in '$n'" }
            lappend l [list $i $n]
        }
        return [lsort -integer -index 0 $l]
    }

    # Constraints for the design top
    # `sys_clk`: name of the system clock
    # `tx_clk`: name of the TX clock
    # `n_ports`: number of codec ports
    proc constraints {} {
        variable N_PORTS;
        variable D_IN_PORTS; variable S_IN_PORTS;
        variable D_OUT_PORTS; variable S_OUT_PORTS;
        variable CLK_SYS_PORT; variable CLK_TX_PORT;

        spw_clocks::create_clocks $CLK_SYS_PORT $CLK_TX_PORT

        for {set i 1} {$i <= $N_PORTS} {incr i} {
            spw_codec::constraints g_codec[$i].u_codec clk_sys clk_tx ${D_IN_PORTS}\[$i\] ${S_IN_PORTS}\[$i\] ${D_OUT_PORTS}\[$i\] ${S_OUT_PORTS}\[$i\]
        }
    }

}

