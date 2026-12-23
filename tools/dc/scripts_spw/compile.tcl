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

# Clock Gating - desabilita quando MIN_BITWIDTH == 0 (variante "nocg")
if {$MIN_BITWIDTH > 0} {
# LGCPJIX1 (variação com enable ativo em nível alto)
# LGCNJIX1 (variação com enable ativo em nível baixo)
set_clock_gating_style -sequential_cell latch \
    -minimum_bitwidth $MIN_BITWIDTH \
    -num_stages $NUM_STAGES \
    -positive_edge_logic {integrated:ixc013g2ng_stdcell_slow_1p08V_125C/LGCPJIX1}
#     # -control_point before \
#     # -control_signal scan_enable \ #retirei
    set GATE_CLOCK_FLAG "-gate_clock"
    puts "INFO: clock gating ENABLED (MIN_BITWIDTH=$MIN_BITWIDTH)"
} else {
    set GATE_CLOCK_FLAG ""
    puts "INFO: clock gating DISABLED (variant=$VARIANT)"
}

if {$SG_BITWIDTH > 0} {
    set_self_gating_options -min_bitwidth $SG_BITWIDTH
    set SELF_GATE_FLAG "-self_gating"
    puts "INFO: self-gating ENABLED (SG_BITWIDTH=$SG_BITWIDTH)"
} else {
    set SELF_GATE_FLAG ""
    puts "INFO: self-gating DISABLED"
}

set_dynamic_optimization true

# SAIF
read_saif -input ${VCS_DIR}/work/router_n${N_PORTS}_router_random_test.saif -instance_name router_top/dut -auto_map_names -verbose
report_saif > $REPORTS_DIR/1_pre_compile_saif.rpt
report_saif -hier -rtl_saif -missing > $REPORTS_DIR/1_pre_compile_saif_missing.rpt



# SAIF - Multiple operating scenarios (MELHORIA, NÂO FEITO AINDA)
# merge_saif -input_list {
#     -input ${VCS_DIR}/work/router_idle.saif                           -weight 80
#     -input ${VCS_DIR}/rwork/outer_n${N_PORTS}_router_random_test.saif -weight 10
#     -input ${VCS_DIR}/work/router_full.saif                           -weight 10
# } -instance_name router_top/dut auto_map_names -output -verbose $REPORTS_DIR/router_merged.saif
# report_saif -hier > $REPORTS_DIR/1_pre_compile_saif.rpt
# report_saif -hier -rtl_saif -missing > $REPORTS_DIR/1_pre_compile_saif_missing.rpt



# Clock-tree power prediction
# Estima a potência da árvore de clock usando as mesmas células que o ICC
# usará na CTS, para que report_power correlacione com o pós-layout.
set cts_cells [get_lib_cells -quiet {*/BUF* */INV* */CLKBUF* */CLKINV*}]

# TODO ANALISAR:
# Warning: Use of set_power_prediction is not recommended. This feature will be obsolete in a future release. Check the man page for more information. (PWR-800)
set_power_prediction true -ct_references $cts_cells

# FIRST SINTESYS
compile_ultra -spg -no_autoungroup {*}$GATE_CLOCK_FLAG {*}$SELF_GATE_FLAG -area_high_effort_script
write_qor_data -label compile -output "$RUN_DIR/qor_data"

# DFT I
#create_test_protocol -infer_clock -infer_asynch
#dft_drc
#preview_dft
#insert_dft

# Reports pós compile
report_timing -delay_type max -max_paths 3 > $REPORTS_DIR/2_post_compile_timing.rpt
report_qor                        > $REPORTS_DIR/2_post_compile_qor.rpt
report_constraints -all_violators > $REPORTS_DIR/2_post_compile_constraints.rpt
report_power       -verbose       > $REPORTS_DIR/2_post_compile_power.rpt
report_clock_gating               > $REPORTS_DIR/2_post_compile_clock_gating.rpt
report_clock_gating -gated        > $REPORTS_DIR/2_post_compile_cg_gated.rpt
report_clock_gating -ungated      > $REPORTS_DIR/2_post_compile_cg_ungated.rpt
report_clock_gating -gating_elements -gated -ungated -verbose > $REPORTS_DIR/2_post_compile_clock_gating_full.rpt
report_self_gating -gated         > $REPORTS_DIR/2_post_compile_sg_gated.rpt
report_self_gating -ungated       > $REPORTS_DIR/2_post_compile_sg_ungated.rpt
check_design                      > $REPORTS_DIR/2_post_compile_check_design.rpt

# Opt
compile_ultra -incremental -spg -no_autoungroup {*}$GATE_CLOCK_FLAG
optimize_netlist -area
write_qor_data -label compile_incr -output "$RUN_DIR/qor_data"

# DFT II
#dft_drc                                        > $REPORTS_DIR/DFT_drc.rpt
#report_scan_path -view existing_dft -chain all > $REPORTS_DIR/DFT_report_scan_path.rpt
#report_constraints -all_violators              > $REPORTS_DIR/DFT_report_constraints.rpt

# Reports pós incremental
report_timing -delay_type max -max_paths 3 -input_pins -nets -transition_time -capacitance > $REPORTS_DIR/3_inc_compile_timing.rpt
report_qor                        > $REPORTS_DIR/3_inc_compile_qor.rpt
report_constraints -all_violators > $REPORTS_DIR/3_inc_compile_constraints.rpt
report_power       -verbose       > $REPORTS_DIR/3_inc_compile_power.rpt
report_clock_gating               > $REPORTS_DIR/3_inc_compile_clock_gating.rpt
report_clock_gating -gated        > $REPORTS_DIR/3_inc_compile_cg_gated.rpt
report_clock_gating -ungated      > $REPORTS_DIR/3_inc_compile_cg_ungated.rpt
report_clock_gating -gating_elements -gated -ungated -verbose > $REPORTS_DIR/3_inc_compile_clock_gating_full.rpt
report_self_gating -gated         > $REPORTS_DIR/3_inc_compile_sg_gated.rpt
report_self_gating -ungated       > $REPORTS_DIR/3_inc_compile_sg_ungated.rpt
check_design                      > $REPORTS_DIR/3_inc_compile_check_design.rpt

# Datapath analysis
analyze_datapath_extraction       > $REPORTS_DIR/3_inc_compile_datapath_extraction.rpt
report_port                       > $REPORTS_DIR/3_report_port.rpt
report_area -hierarchy            > $REPORTS_DIR/3_inc_compile_area_full.rpt
report_power -hierarchy           > $REPORTS_DIR/3_inc_compile_power_full.rpt


######################################################
## Outputs
######################################################

check_design
write_file -format ddc -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.ddc
write_file -format verilog -hierarchy -output ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.v
write_sdc ${OUTPUTS_DIR}/netlist/${DESIGN}_netlist.sdc


