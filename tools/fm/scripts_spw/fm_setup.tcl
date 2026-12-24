# library dir & path
set FM_DIR $FM_DIR
set PDK_MACRO $PDK_MACRO

########## design setting ##########
set N_PORTS 4
set VARIANT "mb4_s2_sg3_dft_none"

########## design name ##########
set DESIGN sw_top
set DESIGN_PORTS ${DESIGN}_N_PORTS${N_PORTS}

# Seleciona o setup correspondente ou aborta com erro
switch -exact $PDK_MACRO {
    "SAED90" {
        source "${SETUP_DIR}/setup_saed90.tcl"
    }
    "SAED32" {
        source "${SETUP_DIR}/setup_saed32.tcl"
    }
    "IHP130" {
        set PDK_BASE     "/pdk/ihp/ihp130"
        set PDK_BASE_LIB "$PROJECT_ROOT/common/pdk/ihp130"

        set LIB_IO_PATH_SETUP     $PDK_BASE/ixc013g2_iocell/db
        set STD_LIB_PATH_SETUP    $PDK_BASE/ixc013g2ng_stdcell/db
        set STD_VERILOG_PATH_SETUP $PDK_BASE/ixc013g2ng_stdcell/verilog/ixc013g2ng_stdcell.v

        # FM-specific: GTECH 
        set GTECH_LIBRARY     "/tools/synopsys/fm/W-2024.09-SP5/libraries/syn/gtech.db"
        set SYNTHETIC_LIBRARY "/tools/synopsys/designcompiler/W-2024.09-SP5-4/libraries/syn/dw_foundation.sldb"

        set LIB_IO_PATH  $LIB_IO_PATH_SETUP
        set STD_LIB_PATH $STD_LIB_PATH_SETUP

        set TARGET_LIBRARY  $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db
        set IOPAD_LIBRARY   $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db

        set SRAM_DB_PATH $PDK_BASE_LIB/sg13g2_sram/db
        set SRAM_MACROS  [list RM_IHPSG13_2P_256x32_c2_bm_bist]

        set sram_library {}
        foreach m $SRAM_MACROS {
            lappend sram_library $SRAM_DB_PATH/${m}_slow_1p08V_125C.db
        }
        set SRAM_LIBRARY $sram_library;

        set_app_var search_path [concat $search_path "." $STD_LIB_PATH $LIB_IO_PATH $SRAM_DB_PATH $RTL_DIR]

        set_app_var link_library "* $TARGET_LIBRARY $SYNTHETIC_LIBRARY $IOPAD_LIBRARY $SRAM_LIBRARY"
    }
    default {
        puts "ERROR: Invalid PDK_NAME '$current_pdk'."
        puts "Valid options are: 'SAED90', 'SAED32', or 'IHP130'."
        exit 1
    }
}

# output dir
set RUN_NAME [clock format [clock seconds] -format "%Y%m%d_%H%M%S"]

set RUN_DIR "${FM_DIR}/runs/N_PORTS_${N_PORTS}/${RUN_NAME}_"

set REPORTS_DIR  "$RUN_DIR/reports/"
set OUTPUTS_DIR  "$RUN_DIR/outputs"
set WORK_DIR  "$RUN_DIR/work"
set SNAPSHOT_DIR "$RUN_DIR/snapshots"
set NETLIST "$OUTPUTS_DIR/netlist"
set SVF "$OUTPUTS_DIR/svf"

set CURRENT_RUN_DIR "$FM_DIR/current_run"
set CURRENT_RUN "$CURRENT_RUN_DIR/N_PORTS_${N_PORTS}"

if {[file exists $RUN_DIR]} {
    error "RUN directory already exists: $RUN_DIR"
}

foreach dir [list $RUN_DIR $REPORTS_DIR $OUTPUTS_DIR $SNAPSHOT_DIR $NETLIST $SVF $CURRENT_RUN_DIR] {
    file mkdir $dir
    puts "Criado: $dir"
}

# remove previous symbolic link
if {[file exists $CURRENT_RUN] || ![catch {file type $CURRENT_RUN}]} {
    file delete $CURRENT_RUN
}

# create new symbolic link
file link -symbolic $CURRENT_RUN $RUN_DIR

set work_path "$WORK_DIR"

if {![file exists $work_path]} {
    file mkdir $work_path
}