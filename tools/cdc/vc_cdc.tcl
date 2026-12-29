# VC SpyGlass CDC/RDC of the standalone codec.
# Run with tools/cdc/run_cdc_codec.sh (needs `source setup.sh`).

set RTL_DIR $::env(RTL_DIR)
set TOOLS_DIR $::env(TOOLS_DIR)
set PDK_MACRO $::env(PDK_MACRO)
set CDC_DIR "${TOOLS_DIR}/cdc"

set design codec

set_app_var enable_cdc true
set_app_var enable_rdc true

# quasi-static signals are declared by hand (create_static below): auto
# inference would take them from ports with an input delay, which is every
# clk_sys input in codec_cdc.sdc
configure_quasi_signal -auto_infer false

# PDK SETUP
set PDK_BASE "/pdk/ihp/ihp130"

set LIB_IO_PATH $PDK_BASE/ixc013g2_iocell/db
set STD_LIB_PATH $PDK_BASE/ixc013g2ng_stdcell/db

# search path for all files
set_app_var search_path [concat $search_path "." $STD_LIB_PATH $LIB_IO_PATH $RTL_DIR]

# library settings: the .db resolves the cells instantiated in rx_ds_fe (u_xor, u_buf)
set target_library      $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db     ;#slow
set synthetic_library   "dw_foundation.sldb"
set iopad_library       $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db   ;#slow

set_app_var link_library "* $target_library $synthetic_library $iopad_library"

# RTL: package first, then common and codec
set v_files {}
lappend v_files "$RTL_DIR/spw_pkg.sv"
set v_files [concat $v_files [lsort [split [exec find "$RTL_DIR/common" -name "*.sv"] "\n"]]]
set v_files [concat $v_files [lsort [split [exec find "$RTL_DIR/codec" -name "*.sv"] "\n"]]]
set v_files [lsearch -all -inline -not -exact $v_files ""]

if {[llength $v_files] == 0} {
    puts "ERROR: No .sv files found in $RTL_DIR"
    exit 1
}

# SYNTHESIS keeps the inline assertion blocks out
analyze -format sverilog -define [list $PDK_MACRO SYNTHESIS] $v_files
elaborate $design

# clocks and port domains
read_sdc "${CDC_DIR}/codec_cdc.sdc"

# Resets, all active low and asynchronous. Declared by hand: inference also
# tags i_tick, i_link_start, i_auto_start and i_link_disable as sync resets.
# i_sys_rstn / i_tx_rstn come from reset_sync at the top, one per domain.
create_reset -name rst_sys -sense low [get_ports i_sys_rstn]
create_reset -name rst_tx  -sense low [get_ports i_tx_rstn]
# functional RX reset: a clk_sys flop driving the async resets of the rx_clk
# domain. It can't be synchronized (rx_clk stops when the line is silent).
create_reset -name rst_rx  -sense low [get_pins u_rx/rx_rstn_func/Q]

# check the rst_rx crossing too (RDC skips asynchronous paths by default)
configure_rdc_corrupt -report_rdc_on_cdc true

# i_run_div is quasi-static: it can't change in Run and is only used in Run,
# so it is not synchronized
create_static -name i_run_div

source "${CDC_DIR}/codec_cdc_waivers.tcl"

check_cdc
report_cdc -verbose -file cdc_verbose.rpt

check_rdc
report_rdc -verbose -file rdc_verbose.rpt

# GUI only: vc_static_shell -gui -f vc_cdc.tcl
if {[info exists ::env(CDC_GUI)]} {
    view_activity
} else {
    exit
}
