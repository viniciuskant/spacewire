# convert_srams.tcl  — run with: lc_shell -f convert_srams.tcl
set PROJECT_ROOT $::env(PROJECT_ROOT)

set src_dir "$PROJECT_ROOT/common/pdk/ihp130/sg13g2_sram/lib"
set out_dir "$PROJECT_ROOT/common/pdk/ihp130/sg13g2_sram/db"

file delete -force $out_dir
file mkdir $out_dir

foreach lib_file [glob $src_dir/*.lib] {
    set name [file rootname [file tail $lib_file]]
    if {[catch {read_lib $lib_file} err]} {
        puts "ERROR reading $lib_file: $err"
        continue
    }
    write_lib $name -format db -output $out_dir/$name.db
    remove_lib $name    ;# free memory before the next one
}
exit
