set tech_tf     $::env(TF_FILE)
set stdcell_lef $::env(STDCELL_LEF)
set iocell_lef  $::env(IOCELL_LEF)
set output_ndm  $::env(NDM_FILE)

create_workspace stdcell_ws -tech $tech_tf

read_lef $stdcell_lef
read_lef $iocell_lef

check_workspace

if {[file exists $output_ndm]} {
    file delete -force $output_ndm
}

commit_workspace -output $output_ndm
exit