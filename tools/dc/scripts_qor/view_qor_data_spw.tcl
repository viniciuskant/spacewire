set N 4
set base  "current_run_spw/N_PORTS_${N}"
set out   "./results_qor/spw/qor/N${N}_compare"
# set runs  [list mb4_s2_sg3_dft_none mb4_s2_sg3_dft_no2ff mb4_s2_sg3_dft_all]
set runs  [list mb2  mb3_s3_dft_all  mb4_s2_dft_all  mb4_s3_dft_none  mb5_s2_dft_no2ff mb3  mb3_s3_dft_no2ff  mb4_s2_dft_no2ff  mb4_sg3  mb5_s2_dft_none mb3_dft_all  mb3_s3_dft_none  mb4_s2_dft_none  mb4_sg4  mb5_s3 mb3_dft_no2ff  mb4  mb4_s2_sg3_dft  mb4_sg8  mb5_s3_dft_all mb3_dft_none  mb4_dft_all  mb4_s2_sg3_dft_all  mb5  mb5_s3_dft_no2ff mb3_s2  mb4_dft_no2ff  mb5_dft_all  mb5_s3_dft_none mb3_s2_dft_all  mb4_dft_none  mb4_s2_sg3_dft_none  mb5_dft_no2ff nocg mb3_s2_dft_no2ff  mb4_s1  mb4_s3  mb5_dft_none mb3_s2_dft_none  mb4_s12_sg3_dft  mb4_s3_dft_all  mb5_s2 mb3_s3  mb4_s2  mb4_s3_dft_no2ff  mb5_s2_dft_all]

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