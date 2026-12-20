set tech_tf      $::env(TF_FILE)
set sram_lef_dir $::env(SRAM_LEF_DIR)
set sram_db_dir  $::env(SRAM_DB_DIR)
set output_ndm   $::env(SRAM_NDM_DIR)

# SRAM macros used by the design
set sram_macros [split $::env(SRAM_MACROS)]

create_workspace sram_ws -tech $tech_tf


foreach macro $sram_macros {

    set lef "$sram_lef_dir/${macro}.lef"

    if {![file exists $lef]} {
        error "Missing SRAM LEF: $lef"
    }

    puts "Reading SRAM LEF: $lef"
    read_lef $lef
}


foreach macro $sram_macros {

    set db_files [glob -nocomplain "$sram_db_dir/${macro}_*.db"]

    if {[llength $db_files] == 0} {
        error "No Liberty DB found for SRAM: $macro"
    }

    foreach db $db_files {
        puts "Reading SRAM DB: $db"
        read_db $db
    }
}

check_workspace

commit_workspace -output $output_ndm
exit
