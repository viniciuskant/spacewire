# PDK SETUP
set PDK_BASE "/pdk/ihp/ihp130"
set PDK_BASE_LIB "$PROJECT_ROOT/common/pdk/ihp130"

set LIB_IO_PATH_SETUP $PDK_BASE/ixc013g2_iocell/db
set STD_LIB_PATH_SETUP $PDK_BASE/ixc013g2ng_stdcell/db
set TECH_FILE $PDK_BASE_LIB/ihp_sg13g2_tech.tf

set LIB_IO_PATH $LIB_IO_PATH_SETUP
set STD_LIB_PATH $STD_LIB_PATH_SETUP

set target_library $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db
set synthetic_library "dw_foundation.sldb"
set iopad_library $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db

set SRAM_DB_PATH  $PDK_BASE_LIB/sg13g2_sram/db
set SRAM_MACROS   [list RM_IHPSG13_2P_256x32_c2_bm_bist]

set sram_library {}
foreach m $SRAM_MACROS {
    lappend sram_library $SRAM_DB_PATH/${m}_slow_1p08V_125C.db
}

set_app_var search_path [concat $search_path "." $STD_LIB_PATH $LIB_IO_PATH $SRAM_DB_PATH]

set_app_var link_library "* $target_library $synthetic_library $iopad_library $sram_library"

# Aponta para as NDMs separadas
set REFERENCE_LIBS [list "$PDK_BASE_LIB/ihp_sg13g2_ndm" "$PDK_BASE_LIB/ihp_sg13g2_sram_ndm"]

# Cria e abre a biblioteca de design NDM
if {[file exists ${DESIGN}.dlib]} {
    file delete -force ${DESIGN}.dlib
}

create_lib ${DESIGN}.dlib -technology $TECH_FILE -ref_libs $REFERENCE_LIBS
open_lib ${DESIGN}.dlib

set_min_library $STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db \
    -min_version $STD_LIB_PATH/ixc013g2ng_stdcell_fast_1p32V_m40C.db

set_min_library $LIB_IO_PATH/ixc013g2_iocell_slow_1p08V_3p0V_125C.db \
    -min_version $LIB_IO_PATH/ixc013g2_iocell_fast_1p32V_3p6V_m40C.db 

foreach m $SRAM_MACROS {
    set_min_library $SRAM_DB_PATH/${m}_slow_1p08V_125C.db \
        -min_version $SRAM_DB_PATH/${m}_fast_1p32V_m55C.db
}