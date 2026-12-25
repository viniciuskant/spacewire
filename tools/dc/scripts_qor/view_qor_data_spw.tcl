set N 4
set base  "current_run_spw/N_PORTS_${N}"
set out   "./results_qor/spw/qor/N${N}_compare"
set runs  [list mb4_s2_sg3_dft_none mb4_s2_sg3_dft_no2ff mb4_s2_sg3_dft_all]

# backup
set bkp_root "./results_qor/backup/spw/N_PORTS_${N}"
file mkdir $bkp_root

foreach r $runs {
    set src [file join $base $r]
    set dst [file join $bkp_root $r]
    if {![file isdirectory $src]} {
        puts "ERRO: nao encontrei $src"
        exit 1
    }
    if {[file exists $dst]} { file delete -force -- $dst }
    puts "INFO: backup $src -> $dst"
    exec cp -rL -- $src $dst
}
puts "INFO: backup completo em $bkp_root"

# QoR
set locs {}
foreach r $runs {
    set d [file join $base $r qor_data]
    if {![file isdirectory $d]} {
        puts "ERRO: nao encontrei $d"
        exit 1
    }
    lappend locs $d
}

file mkdir $out

compare_qor_data -run_locations $locs -run_names $runs -output $out -force
view_qor_data -location $out

exit