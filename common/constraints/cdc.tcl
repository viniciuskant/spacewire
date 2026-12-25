namespace eval cdc {
    # only for 2ff synchronizer
    variable FF1 sync_ff1_reg
    variable FF2 sync_ff2_reg
    variable constrained

    proc sync_2ff {inst src_period dst_period} {
        variable FF1; variable FF2;
        set period [expr {min($src_period, $dst_period)}]
        set to [get_cells $inst/${FF1}*]

        set_max_delay -ignore_clock_latency $period -to $to ;# keeps the route short
        set_false_path -hold -to $to

        # keep the two flops close
        set_max_delay [expr {0.2 * $dst_period}] -from [get_cells $inst/${FF1}*] -to [get_cells $inst/${FF2}*]
    }
    proc sync_2ff_impl {inst} {
        variable FF1; variable FF2;
        set ff [get_cells [list $inst/${FF1}* $inst/${FF2}*]]
        set_dont_retime $ff true
        set_register_merging $ff false
#        set_scan_element false $ff
    }
    # cell names matching pattern, in bit order
    proc _names {pattern} {
        set l {}
        foreach_in_collection c [get_cells $pattern] { lappend l [get_object_name $c] }
        return [lsort -dictionary $l]
    }
    proc _constrain_gray {src_regs ff1_regs ff2_regs src_period dst_period frac} {
        set bound [expr {$frac * min($src_period, $dst_period)}]
        # synchronizer bits are wired one to one: constrain each bit pair, not every combination
        foreach src [_names $src_regs] s1 [_names $ff1_regs] s2 [_names $ff2_regs] {
            # crossing: bit skew below one fastest period
            set_max_delay -ignore_clock_latency $bound -from $src -to $s1
            set_false_path -hold -from $src -to $s1
            # keep the sync FFs close
            set_max_delay [expr {0.2 * $dst_period}] -from $s1 -to $s2
        }
    }
    proc _impl_gray {gray_regs ff1_regs ff2_regs} {
        set ff [get_cells [list $ff1_regs $ff2_regs]]
        set_dont_retime $ff true
#        set_scan_element false $ff
        set_dont_retime [get_cells $gray_regs] true
    }

    proc gray {inst src_period dst_period {frac 0.8}} {
        _constrain_gray $inst/gray_reg* $inst/gray_ff1_reg* $inst/gray_ff2_reg* $src_period $dst_period $frac
    }
    proc gray_impl {inst} {
        _impl_gray $inst/gray_reg* $inst/gray_ff1_reg* $inst/gray_ff2_reg*
        set_ungroup [get_cells $inst] false
    }
    proc afifo {inst wr_period rd_period rd_clk {frac 0.8}} {
        # write pointer
        _constrain_gray $inst/wgray_reg* $inst/rq1_wgray_reg* $inst/rq2_wgray_reg* $wr_period $rd_period $frac
        # read pointer
        _constrain_gray $inst/rgray_reg* $inst/wq1_rgray_reg* $inst/wq2_rgray_reg* $rd_period $wr_period $frac

        set mem [get_cells $inst/mem_reg*]
        set_max_delay -ignore_clock_latency $rd_period -from $mem -to [get_clocks $rd_clk]
        set_false_path -hold                           -from $mem -to [get_clocks $rd_clk]
        # memory
    }
    proc afifo_impl {inst} {
        _impl_gray $inst/wgray_reg* $inst/rq1_wgray_reg* $inst/rq2_wgray_reg*
        _impl_gray $inst/rgray_reg* $inst/wq1_rgray_reg* $inst/wq2_rgray_reg*

        set mem [get_cells $inst/mem_reg*]
        set_dont_retime $mem true

        set_ungroup [get_cells $inst] false
    }

    # apply proc `kind` to every instance of design `ref` directly inside `scope`
    proc each {kind ref scope args} {
        variable constrained
        set cells [get_cells -quiet -filter "ref_name =~ ${ref}*" $scope/*]
        if {[sizeof_collection $cells] == 0} {
            puts "WARNING: cdc::$kind no $ref in $scope"
            return
        }
        foreach_in_collection c $cells {
            set name [get_object_name $c]
            lappend constrained($kind) $name
            $kind $name {*}$args
        }
    }
    proc rstsync {inst dst_period} {
        variable constrained
        variable FF1; variable FF2;
        set s1 [get_cells $inst/${FF1}*]
        set s2 [get_cells $inst/${FF2}*]

        set_false_path -to $s1                                       ;# async input
        set_max_delay [expr {0.2*$dst_period}] -from $s1 -to $s2     ;# keep stages close
        lappend constrained(rstsync) $inst
    }
    proc rstsync_impl {inst} {
        variable FF1; variable FF2;
        set ff [get_cells [list $inst/${FF1}* $inst/${FF2}*]]
        set_dont_retime $ff true
#        set_scan_element false $ff
        set_ungroup [get_cells $inst] false
    }

    # warn about CDC primitives that no cdc::each call constrained
    proc check_coverage {} {
        variable constrained
        set done {}
        foreach k {gray sync_2ff afifo rstsync} {
            if {[info exists constrained($k)]} { lappend done {*}$constrained($k) }
        }
        set all [get_cells -hier -quiet -filter "ref_name =~ sync_2ff* || ref_name =~ sync_gray* || ref_name =~ async_fifo* || ref_name =~ reset_sync*"]
        foreach_in_collection c $all {
            set n [get_object_name $c]
            if {$n ni $done} { puts "WARNING: CDC primitive $n has no CDC constraints" }
        }
    }

}