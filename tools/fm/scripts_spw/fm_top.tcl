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

set_host_options -max_cores 16


set mv_use_fm_gui false
set sh_new_variables true

read_db $TARGET_LIBRARY
read_db $GTECH_LIBRARY
read_db $SYNTHETIC_LIBRARY
if {[info exists SRAM_LIBRARY]} {
    foreach db $SRAM_LIBRARY { read_db $db }
}

set synopsys_auto_setup true
set hdlin_unresolved_modules error


set_svf "${DC_DIR}/current_run_spw/N_PORTS_${N_PORTS}/${VARIANT}/outputs/svf/${DESIGN}_netlist.svf"


set v_files {}
lappend v_files "$RTL_DIR/spw_pkg.sv"
set v_files [concat $v_files [split [exec find "$RTL_DIR/common" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/rmap" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/codec" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/router" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/top" -name "*.sv"] "\n"]]

set my_defines [list SYNTHESIS]
read_sverilog -container r -lib WORK -define $my_defines -vcs $v_files

# set_top r:/WORK/$DESIGN
set_top r:/WORK/$DESIGN -parameter "N_PORTS=$N_PORTS"


# report_black_boxes -r -unresolved
# report_parameters r:/WORK/$DESIGN
# report_design_hierarchy -r

# get_designs r:/WORK/*


get_designs -quiet r:/*sw_in_ctrl_N_PORTS*

# exit

read_verilog -container i -lib WORK "$DC_DIR/current_run_spw/N_PORTS_${N_PORTS}/${VARIANT}/outputs/netlist/${DESIGN}_netlist.v"

set_top i:/WORK/$DESIGN_PORTS

match
#apos o match da para aplicar comandos para tentar achar certos erros e poupar o tempo o verify

# report_svf_operation -status rejected -command constant
# report_svf_operation -status rejected -command ungroup
# ## Para analisar se os nomes batem
# report_designs r:/WORK/* 

report_hdlin_mismatches

set ok [verify]
if {!$ok} {
    analyze_points -failing
}


# 3) relatórios (sempre)
report_status         > $REPORTS_DIR/formality_status.rpt
report_failing_points > $REPORTS_DIR/formality_failing.rpt
report_aborted        > $REPORTS_DIR/formality_aborted.rpt
report_unmatched_points > $REPORTS_DIR/formality_unmatched.rpt

exit
exit
