# Environment & Design Variables
set PROJECT_ROOT $::env(PROJECT_ROOT)
set DC_DIR $::env(DC_DIR)

set DESIGN sw_top

set PDK_BASE "/pdk/ihp/ihp130"
set PDK_BASE_LIB "$PROJECT_ROOT/common/pdk/ihp130"
set OUTPUTS_DIR "$DC_DIR/current_run_spw/outputs"

set TECH_FILE "$PDK_BASE_LIB/ihp_sg13g2_tech.tf"
set NETLIST "$OUTPUTS_DIR/netlist/sw_top_netlist.v"
set SDC "$OUTPUTS_DIR/netlist/sw_top_netlist.sdc"

set NDM_STD "$PDK_BASE_LIB/ihp_sg13g2_ndm"
set NDM_SRAM "$PDK_BASE_LIB/ihp_sg13g2_sram_ndm"

# Library & Design Setup
if {[file exists "sw_top.dlib"]} {
    file delete -force "sw_top.dlib"
}

create_lib sw_top.dlib -technology $TECH_FILE -ref_libs [list $NDM_STD $NDM_SRAM]
open_lib sw_top.dlib

read_verilog $NETLIST
current_block sw_top.dlib:sw_top

read_sdc $SDC
link_block

# GUI & Floorplan Initialization
start_gui

initialize_floorplan -core_utilization 0.7 -side_ratio {1.0 1.0} -core_offset 10
create_placement -floorplan
