set tech_tf      $::env(TECH_LEF)
set sram_lef_dir $::env(SRAM_LEF_DIR)
set sram_mw_lib  $::env(SRAM_MW_LIB)

file delete -force $sram_mw_lib

set sram_lefs [glob -nocomplain -directory $sram_lef_dir *.lef]
read_lef -lib_name $sram_mw_lib -tech_lef_files $tech_tf -cell_lef_files $sram_lefs

open_mw_lib $sram_mw_lib
auExtractBlockagePinVia -lib_name $sram_mw_lib -all
close_mw_lib $sram_mw_lib

exit
