set_fix_multiple_port_nets -all -buffer_constants
current_design $DESIGN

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
        create_port -direction in  scan_in$i
        create_port -direction out scan_out$i
    }


    set_scan_configuration -style multiplexed_flip_flop \
        -chain_count $N_CHAINS -clock_mixing mix_clocks

    if {[sizeof_collection [get_ports -quiet clk_sys]] > 0} {
        foreach clk {clk_sys clk_tx i_test_clk} {
            set_dft_signal -view existing_dft -type ScanClock -port $clk -timing {45 55}
        }
        set_dft_signal -view existing_dft -type Reset -port rstn -active_state 0
    } else {
        foreach clk {i_sys_clk i_tx_clk i_test_clk} {
            set_dft_signal -view existing_dft -type ScanClock -port $clk -timing {45 55}
        }
        set_dft_signal -view existing_dft -type Reset -port i_sys_rstn -active_state 0
        set_dft_signal -view existing_dft -type Reset -port i_tx_rstn  -active_state 0
    }

    set_dft_signal -view existing_dft -type TestMode -port i_test_mode -active_state 1
    set_dft_signal -view spec         -type TestMode -port i_test_mode -active_state 1
    set_dft_signal -view spec -type ScanEnable -port scan_en -active_state 1
    for {set i 0} {$i < $N_CHAINS} {incr i} {
        set_dft_signal -view spec -type ScanDataIn  -port scan_in$i
        set_dft_signal -view spec -type ScanDataOut -port scan_out$i
        set_scan_path chain$i -view spec -scan_data_in scan_in$i -scan_data_out scan_out$i
    }

    set SCAN_SYNC [expr {[info exists env(SCAN_SYNC)] ? $env(SCAN_SYNC) : "all"}]

    if {[info exists env(SCAN_SYNC)]} {
        set scan_sync_src "definida no ambiente"
    } else {
        set scan_sync_src "NAO definida, usando default 'all'"
    }
    puts "INFO: SCAN_SYNC efetivo = '$SCAN_SYNC' (env $scan_sync_src)"

    if {$SCAN_SYNC ni {all no2ff none}} {
        puts "WARNING: SCAN_SYNC='$SCAN_SYNC' nao reconhecido (validos: all, no2ff, none) - usando default 'all'"
        set SCAN_SYNC "all"
    }

    set pats {}
    if {$SCAN_SYNC eq "no2ff"} {
        set pats {*u_2ff_*sync_ff*}
        puts "INFO: SCAN_SYNC=no2ff -> excluindo apenas sincronizadores 2FF: [llength $pats] padrao(oes)"
    } elseif {$SCAN_SYNC eq "none"} {
        set pats {*u_2ff_*sync_ff* *u_rst_*sync_ff* *u_afifo*gray_reg* *u_gray_*gray_ff*}
        puts "INFO: SCAN_SYNC=none -> excluindo 2FF, reset sync, AFIFO gray e gray FF: [llength $pats] padrao(oes)"
    } else {
        puts "INFO: SCAN_SYNC='$SCAN_SYNC' -> nenhum padrao de exclusao aplicado (scan em todos os FFs)"
    }

    if {[llength $pats] > 0} {
        puts "INFO: padroes de exclusao de scan:"
        foreach p $pats { puts "INFO:   - $p" }
    }

    foreach p $pats {
        set c [get_cells -quiet -hierarchical -filter "full_name =~ $p"]
        puts "INFO: [sizeof_collection $c] cells excluded from scan ($p)"
        if {[sizeof_collection $c] > 0} { set_scan_element false $c }
    }

} else {
    set SCAN_FLAG ""
    set_case_analysis 0 [get_ports i_test_mode]
}

# Clock Gating - desabilita quando MIN_BITWIDTH == 0 (variante "nocg")
if {$MIN_BITWIDTH > 0} {
    if {$DFT} {
        set cg_cell "LSGCPJIX1"
        set cg_args [list -sequential_cell latch \
            -minimum_bitwidth $MIN_BITWIDTH \
            -num_stages $NUM_STAGES \
            -control_point before \
            -control_signal scan_enable \
            -positive_edge_logic "integrated:$cg_cell"]
    } else {
        set cg_cell "LGCPJIX1"
        set cg_args [list -sequential_cell latch \
            -minimum_bitwidth $MIN_BITWIDTH \
            -num_stages $NUM_STAGES \
            -positive_edge_logic "integrated:$cg_cell"]
    }
    set_clock_gating_style {*}$cg_args
    set GATE_CLOCK_FLAG "-gate_clock"
    puts "INFO: clock gating ENABLED (MIN_BITWIDTH=$MIN_BITWIDTH, DFT=$DFT, cell=$cg_cell)"
} else {
    set GATE_CLOCK_FLAG ""
    puts "INFO: clock gating DISABLED (variant=$VARIANT)"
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


# Clock-tree power prediction
# Estima a potência da árvore de clock usando as mesmas células que o ICC
# usará na CTS, para que report_power correlacione com o pós-layout.
set cts_cells [get_lib_cells -quiet {*/BUF* */INV* */CLKBUF* */CLKINV*}]

# TODO ANALISAR:
# Warning: Use of set_power_prediction is not recommended. This feature will be obsolete in a future release. Check the man page for more information. (PWR-800)
set_power_prediction true -ct_references $cts_cells

set_dft_configuration -connect_clock_gating enable

# FIRST SINTESYS
compile_ultra -spg -no_autoungroup {*}$GATE_CLOCK_FLAG {*}$SELF_GATE_FLAG {*}$SCAN_FLAG -area_high_effort_script
write_qor_data -label compile -output "$RUN_DIR/qor_data"

# TODO essa linha veio do codec.tcl, pois ela lida antes impede que as células sejam mapeadas
set_dont_touch [get_cells -hierarchical *rx_rstn_reg*]

if {$DFT} {
    identify_clock_gating

    create_test_protocol
    write_test_protocol -output $REPORTS_DIR/DFT_protocol.spf

    dft_drc -verbose      > $REPORTS_DIR/DFT_drc_pre.rpt
    preview_dft -show all > $REPORTS_DIR/DFT_preview.rpt

    insert_dft
}

# Reports pós compile
report_timing -delay_type max -max_paths 3 > $REPORTS_DIR/2_post_compile_timing.rpt
report_qor                        > $REPORTS_DIR/2_post_compile_qor.rpt
report_constraints -all_violators > $REPORTS_DIR/2_post_compile_constraints.rpt
report_power       -verbose       > $REPORTS_DIR/2_post_compile_power.rpt
check_design                      > $REPORTS_DIR/2_post_compile_check_design.rpt

# Opt
compile_ultra -incremental -spg -no_autoungroup {*}$SCAN_FLAG {*}$GATE_CLOCK_FLAG {*}$SELF_GATE_FLAG

# DFT II
if {$DFT} {
    dft_drc -coverage_estimate                     > $REPORTS_DIR/DFT_drc_post.rpt
    dft_drc -verbose                               > $REPORTS_DIR/DFT_drc_post_verbose.rpt
    report_scan_path -view existing_dft -chain all > $REPORTS_DIR/DFT_scan_path.rpt
    report_dft_signal -view existing_dft           > $REPORTS_DIR/DFT_signals.rpt
    report_dft_signal -view spec                   > $REPORTS_DIR/DFT_signals_spec.rpt
    report_clock_gating -ungated                   > $REPORTS_DIR/CG_report.rpt

    # Fanout das portas de teste (antes do set_case_analysis)
    redirect -file $REPORTS_DIR/DFT_test_ports.rpt {
        foreach port {i_test_clk i_test_mode} {
            set p [get_ports -quiet $port]
            if {[sizeof_collection $p] == 0} {
                puts "ERRO: porta $port nao existe no design"
                continue
            }

            set ends [all_fanout -flat -endpoints_only -from $p]

            puts "============================================================"
            puts "Porta: $port"
            puts "Endpoints no fanout: [sizeof_collection $ends]"
            puts "============================================================"
            foreach_in_collection e $ends {
                puts "  [get_object_name $e]"
            }
            puts ""
        }
    }

    # Modo funcional para os relatorios de timing, area e potencia
    set_case_analysis 0 [get_ports i_test_mode]
    set_case_analysis 0 [get_ports scan_en]
}

if {$DFT} {
    set_case_analysis 0 [get_ports i_test_mode]
    set_case_analysis 0 [get_ports scan_en]
}

write_qor_data -label compile_incr -output "$RUN_DIR/qor_data"

# Reports pós incremental
report_timing -delay_type max -max_paths 3 -input_pins -nets -transition_time -capacitance > $REPORTS_DIR/3_inc_compile_timing.rpt
report_timing -delay_type max -max_paths 3 -input_pins -nets -transition_time -capacitance
report_qor                        > $REPORTS_DIR/3_inc_compile_qor.rpt
report_constraints -all_violators > $REPORTS_DIR/3_inc_compile_constraints.rpt
report_power       -verbose       > $REPORTS_DIR/3_inc_compile_power.rpt
check_design                      > $REPORTS_DIR/3_inc_compile_check_design.rpt

# Datapath analysis
analyze_datapath_extraction       > $REPORTS_DIR/3_inc_compile_datapath_extraction.rpt

report_port                       > $REPORTS_DIR/3_inc_compile_port.rpt
report_area -hierarchy            > $REPORTS_DIR/3_inc_compile_area_full.rpt
report_power -hierarchy           > $REPORTS_DIR/3_inc_compile_power_full.rpt

# Sync Report
set ff1 [get_cells -quiet -hierarchical -filter "full_name =~ *u_2ff_*sync_ff1_reg*"]
set ff2 [get_cells -quiet -hierarchical -filter "full_name =~ *u_2ff_*sync_ff2_reg*"]

set ff1_clk [get_pins -quiet -of_objects $ff1 -filter "name == C"]
set ff2_d   [get_pins -quiet -of_objects $ff2 -filter "name == D"]

puts "INFO: sync pins: [sizeof_collection $ff1_clk] origem, [sizeof_collection $ff2_d] destino"
report_timing -from $ff1_clk -to $ff2_d -delay_type max -max_paths 32 > $REPORTS_DIR/3_sync_timing.rpt


######################################################
## Outputs
######################################################

check_design
write_file -format ddc -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.ddc
write_file -format verilog -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.v
write_sdc ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.sdc

