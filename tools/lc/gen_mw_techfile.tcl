set tech_lef    $::env(TECH_LEF)
set stdcell_lef $::env(STDCELL_LEF)
set iocell_lef  $::env(IOCELL_LEF)
set mw_lib_name $::env(MW_LIB_NAME)
set tech_tf     $::env(TF_FILE)

set lef_list [list $stdcell_lef $iocell_lef]

read_lef -lib_name $mw_lib_name -tech_lef_files $tech_lef -cell_lef_files $lef_list
write_mw_lib_files $mw_lib_name -technology -output $tech_tf
exit