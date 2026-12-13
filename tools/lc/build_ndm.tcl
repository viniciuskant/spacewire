set tech_tf      $::env(TF_FILE)
set stdcell_lef  $::env(STDCELL_LEF)
set iocell_lef   $::env(IOCELL_LEF)
set output_ndm   $::env(NDM_DIR)
set stdcell_db   $::env(STDCELL_DB)
set physical_only_lef "$::env(PDK_BASE)/ixc013g2ng_stdcell/lef/ixc013g2ng_phys.lef"

create_workspace stdcell_ws -tech $tech_tf

read_lef $stdcell_lef

read_lef $iocell_lef

read_lef $physical_only_lef

read_db $stdcell_db

if {[info exists ::env(STDCELL_FAST_DB)] &&
    [file exists $::env(STDCELL_FAST_DB)]} {

    puts "Reading fast corner: $::env(STDCELL_FAST_DB)"
    read_db $::env(STDCELL_FAST_DB)
}

check_workspace

commit_workspace -output $output_ndm

exit
