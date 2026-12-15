set PROJECT_ROOT $::env(PROJECT_ROOT)

set RTL_DIR $::env(RTL_DIR)
set VERIF_DIR $::env(VERIF_DIR)
set CONSTRAINTS_DIR $::env(CONSTRAINTS_DIR)
set PDK_CONFIG $::env(PDK_CONFIG)
set SETUP_DIR $::env(SETUP_DIR)
set TOOLS_DIR $::env(TOOLS_DIR)

set DC_DIR $::env(DC_DIR)
set FC_DIR $::env(FC_DIR)
set FM_DIR $::env(FM_DIR)
set VCS_DIR $::env(VCS_DIR)

set PDK_MACRO $::env(PDK_MACRO)

set SCRIPTS_DIR "${FM_DIR}/scripts_spw"

source "${SCRIPTS_DIR}/fm_setup.tcl"

set mv_use_fm_gui false
set sh_new_variables true

read_db $TARGET_LIBRARY
read_db $GTECH_LIBRARY
read_db $SYNTHETIC_LIBRARY
if {[info exists SRAM_LIBRARY]} {
    foreach db $SRAM_LIBRARY { read_db $db }
}

set synopsys_auto_setup true
set hdlin_parameter_override [list N_PORTS $N_PORTS]

set_svf "${DC_DIR}/current_run_spw/outputs/svf/${DESIGN}_netlist.svf"

set v_files {}
lappend v_files "$RTL_DIR/spw_pkg.sv"
set v_files [concat $v_files [split [exec find "$RTL_DIR/common" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/rmap" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/codec" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/router" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/top" -name "*.sv"] "\n"]]

set my_defines [list $PDK_MACRO SYNTHESIS]
read_sverilog -container r -lib WORK -define $my_defines -vcs $v_files

get_designs -quiet r:/*

set_top r:/WORK/$DESIGN

read_verilog -container i -lib WORK "$DC_DIR/current_run_spw/outputs/netlist/${DESIGN}_netlist.v"

set_top i:/WORK/$DESIGN_PORTS

match
#apos o match da para aplicar comandos para tentar achar certos erros e poupar o tempo o verify

verify

if {!$ok} {
    analyze_points -failing
}

# 3) relatórios (sempre)
report_status         > $REPORTS_DIR/formality_status.rpt
report_failing_points > $REPORTS_DIR/formality_failing.rpt
report_aborted        > $REPORTS_DIR/formality_aborted.rpt
report_unmatched_points > $REPORTS_DIR/formality_unmatched.rpt

# exit
