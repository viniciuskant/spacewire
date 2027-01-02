set DESIGN_TOP ${DESIGN}_N_PORTS${N_PORTS}
current_design $DESIGN_TOP

set_fix_multiple_port_nets -all -buffer_constants
set compile_ultra_ungroup_dw false

# --- Protect explicitly instantiated I/O cells ---
# Note: corner/filler/power_cut are physical-only (LEF-only, no logical model)
#       and are therefore created in ICC2, not instantiated in RTL.
foreach pat {PAD_* VDD_* VSS_* IOVDD_* IOVSS_*} {
    set c [get_cells -quiet $pat]
    if {[sizeof_collection $c] > 0} {
        set_dont_touch $c
        puts "INFO: dont_touch applied to [sizeof_collection $c] cells matching '$pat'"
    } else {
        puts "ERROR: no cell matched '$pat' - check top_pad.sv"
    }
}

set_verification_top
set_app_var compile_high_effort_area true


# DFT I
if {$DFT} {
    set SCAN_FLAG "-scan"

    create_port -direction in scan_en
    for {set i 0} {$i < $N_CHAINS} {incr i} {
        create_port -direction in scan_in$i
        create_port -direction out scan_out$i
    }

    set_scan_configuration -style multiplexed_flip_flop -chain_count $N_CHAINS -clock_mixing no_mix

    foreach clk {clk_sys clk_tx i_test_clk} {
        set_dft_signal -view existing_dft -type ScanClock -port $clk -timing {45 55}
    }
    set_dft_signal -view existing_dft -type Reset -port rstn -active_state 0
    set_dft_signal -view spec -type Reset -port rstn -active_state 0

    set_dft_signal -view existing_dft -type TestMode -port i_test_mode -active_state 1
    set_dft_signal -view spec -type TestMode -port i_test_mode -active_state 1
    
    set_dft_signal -view spec -type ScanEnable -port scan_en -active_state 1
    for {set i 0} {$i < $N_CHAINS} {incr i} {
        set_dft_signal -view spec -type ScanDataIn -port scan_in$i
        set_dft_signal -view spec -type ScanDataOut -port scan_out$i
        set_scan_path chain$i -view spec -scan_data_in scan_in$i -scan_data_out scan_out$i
    }

    set SCAN_SYNC [expr {[info exists env(SCAN_SYNC)] ? $env(SCAN_SYNC) : "all"}]

    if {[info exists env(SCAN_SYNC)]} {
        set scan_sync_src "set in environment"
    } else {
        set scan_sync_src "NOT set, using default 'all'"
    }
    puts "INFO: Effective SCAN_SYNC = '$SCAN_SYNC' (env $scan_sync_src)"

    if {$SCAN_SYNC ni {all no2ff none}} {
        puts "WARNING: Unrecognized SCAN_SYNC='$SCAN_SYNC' (valid: all, no2ff, none) - using default 'all'"
        set SCAN_SYNC "all"
    }

    set pats {}
    if {$SCAN_SYNC eq "no2ff"} {
        set pats {*u_2ff_*sync_ff*}
        puts "INFO: SCAN_SYNC=no2ff -> excluding 2FF synchronizers only: [llength $pats] pattern(s)"
    } elseif {$SCAN_SYNC eq "none"} {
        set pats {*u_2ff_*sync_ff* *u_rst_*sync_ff* *u_afifo*/rq?_wgray_reg* *u_afifo*/wq?_rgray_reg* *u_gray_*/gray_ff?_reg*}
        puts "INFO: SCAN_SYNC=none -> excluding 2FF, reset sync, AFIFO gray, and gray FFs: [llength $pats] pattern(s)"
    } else {
        puts "INFO: SCAN_SYNC='$SCAN_SYNC' -> no exclusion patterns applied (scanning all FFs)"
    }

    if {[llength $pats] > 0} {
        puts "INFO: Scan exclusion patterns:"
        foreach p $pats {puts "INFO:   - $p"}
    }

    foreach p $pats {
        set c [get_cells -quiet -hierarchical -filter "full_name =~ $p"]
        puts "INFO: [sizeof_collection $c] cells excluded from scan ($p)"
        if {[sizeof_collection $c] > 0} {set_scan_element false $c}
    }
} else {
    set SCAN_FLAG ""
    set_case_analysis 0 [get_ports i_test_mode]
}

set one_stage {u_mem u_tc}
if {$MIN_BITWIDTH == 3} {
    for {set i 0} {$i <= 4} {incr i} {lappend one_stage "g_port\[$i\].u_in"}
    for {set i 1} {$i <= 4} {incr i} {lappend one_stage "g_codec\[$i\].u_codec/u_rx/u_dec"}
} elseif {$MIN_BITWIDTH == 6} {
    lappend one_stage u_port0/u_tx_fifo u_port0/u_rx_fifo
} elseif {$MIN_BITWIDTH == 8} {
    lappend one_stage u_port0/u_tx_fifo u_port0/u_rx_fifo
    for {set i 1} {$i <= 4} {incr i} {
        lappend one_stage "g_codec\[$i\].u_codec/u_tx_buf" "g_codec\[$i\].u_codec/u_rx_buf"
    }
}
puts "INFO: 1 estagio em: $one_stage"

# Clock Gating - disables when MIN_BITWIDTH == 0 (variant "nocg")
if {$MIN_BITWIDTH > 0} {

    if {$DFT} {
        set cg_cell "LSGCPJIX1"

        set cg_args [list \
            -sequential_cell latch \
            -minimum_bitwidth $MIN_BITWIDTH \
            -num_stages $NUM_STAGES \
            -control_point before \
            -control_signal scan_enable \
            -positive_edge_logic "integrated:$cg_cell"]

    } else {
        set cg_cell "LGCPJIX1"

        set cg_args [list \
            -sequential_cell latch \
            -minimum_bitwidth $MIN_BITWIDTH \
            -num_stages $NUM_STAGES \
            -positive_edge_logic "integrated:$cg_cell"]
    }

    # Enable instance-specific clock gating styles.
    set power_cg_iscgs_enable true

    # Global style: all instances use NUM_STAGES.
    set_clock_gating_style {*}$cg_args

    # Local override: u_mem always uses one stage.
    if {$NUM_STAGES > 1} {

        set cg_mem_args [list \
            -sequential_cell latch \
            -minimum_bitwidth $MIN_BITWIDTH \
            -num_stages 1 \
            -positive_edge_logic "integrated:$cg_cell" \
            -instances $one_stage]

        if {$DFT} {
            lappend cg_mem_args \
                -control_point before \
                -control_signal scan_enable
        }

        set_clock_gating_style {*}$cg_mem_args

        puts "INFO: GLOBAL clock gating stages = $NUM_STAGES"
        puts "INFO: u_mem clock gating stages = 1"
        puts "INFO: ICG cell = $cg_cell"

    } else {

        puts "INFO: clock gating stages = 1 (global)"
    }

    set GATE_CLOCK_FLAG "-gate_clock"

} else {

    set GATE_CLOCK_FLAG ""
    puts "INFO: clock gating DISABLED"
}


# Self Clock Gating
if {$SG_BITWIDTH > 0} {
    set_self_gating_options -min_bitwidth $SG_BITWIDTH
    set SELF_GATE_FLAG "-self_gating"
    puts "INFO: self-gating ENABLED (SG_BITWIDTH=$SG_BITWIDTH)"
} else {
    set SELF_GATE_FLAG ""
    puts "INFO: self-gating DISABLED"
}

# SAIF
read_saif -input ${VCS_DIR}/work/router_n${N_PORTS}_router_random_test.saif -instance_name router_top/dut -auto_map_names -verbose
report_saif > $REPORTS_DIR/1_pre_compile_saif.rpt
report_saif -hier -rtl_saif -missing > $REPORTS_DIR/1_pre_compile_saif_missing.rpt

# SAIF - Multiple operating scenarios (TODO: NOT YET IMPLEMENTED)
# merge_saif -input_list {
#     -input ${VCS_DIR}/work/router_idle.saif                           -weight 80
#     -input ${VCS_DIR}/rwork/outer_n${N_PORTS}_router_random_test.saif -weight 10
#     -input ${VCS_DIR}/work/router_full.saif                           -weight 10
# } -instance_name router_top/dut auto_map_names -output -verbose $REPORTS_DIR/router_merged.saif
# report_saif -hier > $REPORTS_DIR/1_pre_compile_saif.rpt
# report_saif -hier -rtl_saif -missing > $REPORTS_DIR/1_pre_compile_saif_missing.rpt


set_dynamic_optimization true
set_dft_configuration -connect_clock_gating enable

# Check Physical Guidance
compile_ultra -check_only -spg

# FIRST SINTESYS
compile_ultra -spg -no_autoungroup {*}$GATE_CLOCK_FLAG {*}$SELF_GATE_FLAG {*}$SCAN_FLAG
write_qor_data -label compile -output "$RUN_DIR/qor_data"


if {$DFT} {
    identify_clock_gating

    create_test_protocol
    write_test_protocol -output $REPORTS_DIR/DFT_protocol.spf

    dft_drc -verbose > $REPORTS_DIR/DFT_drc_pre.rpt
    preview_dft -show all > $REPORTS_DIR/DFT_preview.rpt

    insert_dft
}


# Post-compilation reports
report_timing -delay_type max -max_paths 3 > $REPORTS_DIR/2_post_compile_timing.rpt
report_qor > $REPORTS_DIR/2_post_compile_qor.rpt
report_power -verbose > $REPORTS_DIR/2_post_compile_power.rpt

report_constraints -all_violators > $REPORTS_DIR/2_post_compile_constraints.rpt
report_clock_gating > $REPORTS_DIR/2_post_compile_clock_gating.rpt
report_clock_gating -gated > $REPORTS_DIR/2_post_compile_cg_gated.rpt
report_clock_gating -ungated > $REPORTS_DIR/2_post_compile_cg_ungated.rpt
report_clock_gating -gating_elements -gated -ungated -verbose > $REPORTS_DIR/2_post_compile_clock_gating_full.rpt
report_self_gating -gated > $REPORTS_DIR/2_post_compile_sg_gated.rpt
report_self_gating -ungated > $REPORTS_DIR/2_post_compile_sg_ungated.rpt
all_high_fanout -nets > $REPORTS_DIR/2_post_compile_high_fanout.rpt
check_design > $REPORTS_DIR/2_post_compile_check_design.rpt

set nets [get_nets -hierarchical *]
get_switching_activity $nets > $REPORTS_DIR/2_post_compile_switching_activity.rpt

# Opt
compile_ultra -incremental -spg -no_autoungroup {*}$GATE_CLOCK_FLAG {*}$SELF_GATE_FLAG {*}$SCAN_FLAG
optimize_netlist -area


# DFT II
if {$DFT} {
    dft_drc -coverage_estimate > $REPORTS_DIR/DFT_drc_post.rpt
    dft_drc -verbose > $REPORTS_DIR/DFT_drc_post_verbose.rpt
    report_scan_path -view existing_dft -chain all > $REPORTS_DIR/DFT_scan_path.rpt
    report_dft_signal -view existing_dft > $REPORTS_DIR/DFT_signals.rpt

    redirect -file $REPORTS_DIR/DFT_test_ports.rpt {
        foreach port {i_test_clk i_test_mode} {
            set p [get_ports -quiet $port]
            if {[sizeof_collection $p] == 0} {
                puts "ERRO: porta $port nao existe no design"
                continue
            }
            set ends [all_fanout -flat -endpoints_only -from $p]
            puts "Porta: $port - Endpoints no fanout: [sizeof_collection $ends]"
            foreach_in_collection e $ends {
                puts "  [get_object_name $e]"
            }
        }
    }

    # Functional mode for timing, area, and power reports
    set_case_analysis 0 [get_ports i_test_mode]
    set_case_analysis 0 [get_ports scan_en]
    set_case_analysis 0 [get_ports i_test_clk]
}

write_qor_data -label compile_incr -output "$RUN_DIR/qor_data"

# Post-incremental reports
report_timing -delay_type max -max_paths 3 -input_pins -nets -transition_time -capacitance > $REPORTS_DIR/3_inc_compile_timing.rpt
report_qor > $REPORTS_DIR/3_inc_compile_qor.rpt
report_power -verbose > $REPORTS_DIR/3_inc_compile_power.rpt

report_constraints -all_violators > $REPORTS_DIR/3_inc_compile_constraints.rpt
all_high_fanout -nets > $REPORTS_DIR/3_inc_compile_high_fanout.rpt
check_design > $REPORTS_DIR/3_inc_compile_check_design.rpt

report_clock_gating > $REPORTS_DIR/3_inc_compile_clock_gating.rpt
report_clock_gating -gated > $REPORTS_DIR/3_inc_compile_cg_gated.rpt
report_clock_gating -ungated > $REPORTS_DIR/3_inc_compile_cg_ungated.rpt
report_clock_gating -gating_elements -gated -ungated -verbose > $REPORTS_DIR/3_inc_compile_clock_gating_full.rpt
report_self_gating -gated > $REPORTS_DIR/3_inc_compile_sg_gated.rpt
report_self_gating -ungated > $REPORTS_DIR/3_inc_compile_sg_ungated.rpt


# Datapath analysis
analyze_datapath_extraction > $REPORTS_DIR/3_inc_compile_datapath_extraction.rpt
report_port > $REPORTS_DIR/3_report_port.rpt
report_area -hierarchy > $REPORTS_DIR/3_inc_compile_area_full.rpt
report_power -hierarchy > $REPORTS_DIR/3_inc_compile_power_full.rpt


# Sync Report
set ff1 [get_cells -quiet -hierarchical -filter "full_name =~ *u_2ff_*sync_ff1_reg*"]
set ff2 [get_cells -quiet -hierarchical -filter "full_name =~ *u_2ff_*sync_ff2_reg*"]

set ff1_clk [get_pins -quiet -of_objects $ff1 -filter "name == C"]
set ff2_d [get_pins -quiet -of_objects $ff2 -filter "name == D"]

puts "INFO: sync pins: [sizeof_collection $ff1_clk] origem, [sizeof_collection $ff2_d] destino"
report_timing -from $ff1_clk -to $ff2_d -delay_type max -max_paths 32 > $REPORTS_DIR/3_sync_timing.rpt

# Outputs
write_file -format ddc -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.ddc
write_file -format verilog -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.v
write_sdc ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.sdc

if {$DFT} {
    write_test_protocol -output ${OUTPUTS_DIR}/netlist/${DESIGN}.spf
    write_scan_def -output ${OUTPUTS_DIR}/netlist/${DESIGN}.scandef
}
