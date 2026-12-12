# PDK SETUP
set PDK_BASE "/pdk/ihp/ihp130"
set PDK_BASE_LIB "$PROJECT_ROOT/common/pdk/ihp130"

set LIB_IO_PATH_SETUP $PDK_BASE/ixc013g2_iocell/db
set STD_LIB_PATH_SETUP $PDK_BASE/ixc013g2ng_stdcell/db
set STD_VERILOG_PATH_SETUP $PDK_BASE/ixc013g2ng_stdcell/verilog/ixc013g2ng_stdcell.v
set TECH_FILE $PDK_BASE_LIB/ihp_sg13g2_tech.tf


# library dir & path
set LIB_IO_PATH $LIB_IO_PATH_SETUP
set STD_LIB_PATH $STD_LIB_PATH_SETUP

set_app_var mw_reference_library "$PDK_BASE_LIB/ihp_sg13g2_mw"

# search path for all files
set_app_var search_path [concat $search_path "." $STD_LIB_PATH $LIB_IO_PATH $RTL_DIR]


# library settings
set target_library      $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db	    ;#slow
set synthetic_library   "dw_foundation.sldb"
set iopad_library	    $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db 	;#slow

# SRAM macros (IHP open PDK; .db gerado por tools/lc/convert_srams.tcl)
set STD_MW_LIB  "$PDK_BASE_LIB/ihp_sg13g2_mw"
set SRAM_MW_LIB "$PDK_BASE_LIB/sg13g2_sram/sram_mw"

set_app_var mw_reference_library [list $STD_MW_LIB $SRAM_MW_LIB]

if {[file exists ./${DESIGN}.mwlib]} {
    catch {close_mw_lib ./${DESIGN}.mwlib}
    file delete -force ./${DESIGN}.mwlib
}

create_mw_lib ./${DESIGN}.mwlib -technology $TECH_FILE -mw_reference_library $mw_reference_library
open_mw_lib ./${DESIGN}.mwlib

set SRAM_DB_PATH  $PDK_BASE_LIB/sg13g2_sram/db
set SRAM_LEF_PATH $PDK_BASE_LIB/sg13g2_sram/lef
set SRAM_MACROS   [list RM_IHPSG13_2P_256x32_c2_bm_bist]

set sram_library {}
foreach m $SRAM_MACROS {
    lappend sram_library $SRAM_DB_PATH/${m}_slow_1p08V_125C.db
}

# Corrigido: removido o 'a' no final da linha
set_app_var search_path [concat $search_path $SRAM_DB_PATH]

set_app_var link_library "* $target_library $synthetic_library $iopad_library $sram_library"


# min/max (BC-WC): each lib max (slow) gets its version min (fast)
set_min_library $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db \
    -min_version $STD_LIB_PATH/ixc013g2ng_stdcell_fast_1p32V_m40C.db

set_min_library $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db \
    -min_version $LIB_IO_PATH/ixc013g2_iocell_fast_1p32V_3p6V_m40C.db 

foreach m $SRAM_MACROS {
    set_min_library $SRAM_DB_PATH/${m}_slow_1p08V_125C.db \
        -min_version $SRAM_DB_PATH/${m}_fast_1p32V_m55C.db
}
