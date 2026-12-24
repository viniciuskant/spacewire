set DESIGN_TOP ${DESIGN}_N_PORTS${N_PORTS}

# read in design
# do not put testbench in the list below
set_app_var hdlin_enable_hier_map true
set_app_var hdlin_generate_naming_style "%s_%d"
set verilogout_show_unconnected_pins true

set v_files {}
lappend v_files "$RTL_DIR/spw_pkg.sv"
set v_files [concat $v_files [split [exec find "$RTL_DIR/common" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/rmap" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/codec" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/router" -name "*.sv"] "\n"]]
set v_files [concat $v_files [split [exec find "$RTL_DIR/top" -name "*.sv"] "\n"]]
set v_files [lsearch -all -inline -not -exact $v_files ""]

set my_defines "$PDK_MACRO SYNTHESIS"
set hdlin_parameter_override [list N_PORTS $N_PORTS]


if {[llength $v_files] > 0} {
    analyze -format sverilog -define $my_defines $v_files
} else {
    puts "ERROR: No .sv files found in $RTL_DIR"
}

# Elaborate top module
# No seu read.tcl, altere a linha do elaborate para:
elaborate $DESIGN -parameters "N_PORTS=$N_PORTS"


# Select top module
current_design $DESIGN_TOP

# Check hierarchy
link

# check design
check_design > $REPORTS_DIR/dc_check_design.rpt
