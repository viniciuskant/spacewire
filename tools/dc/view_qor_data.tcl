set N 8
set base  "current_run_spw/N_PORTS_${N}"
set out   "./results/qor/N${N}_compare"
set runs  [list nocg mb2 mb3 mb4 mb5]

set locs {}
foreach r $runs {
    set d "${base}/${r}/qor_data"
    if {![file isdirectory $d]} {
        puts "ERRO: nao encontrei $d"
        exit 1
    }
    lappend locs $d
}

file mkdir ./results/qor

compare_qor_data -run_locations $locs -run_names $runs -output $out -force
view_qor_data -location $out

exit

