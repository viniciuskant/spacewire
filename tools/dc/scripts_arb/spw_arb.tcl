# Fluxo do roteador (scripts_spw/dc_top.tcl) + área e slack dos árbitros de saída; chamado pelo run_dc_spw_arb.sh
source "$::env(DC_DIR)/scripts_spw/dc_top.tcl"

set ARB_NAME $::env(ARB_NAME)

# Área: report_area -hierarchy do fluxo (mesmos nomes do utils/plot_area_spw.py)
set f [open "$REPORTS_DIR/3_inc_compile_area_full.rpt"]
set txt [read $f]
close $f
set area_chip ""
set area_xbar ""
set area_arb 0.0
set n_arb 0
foreach line [split $txt "\n"] {
    set w [regexp -all -inline {\S+} $line]
    if {[llength $w] < 2} { continue }
    set name [lindex $w 0]
    set a [string map {, ""} [lindex $w 1]]
    if {![string is double -strict $a]} { continue }
    if {[regexp {^sw_top_N_PORTS\d+$} $name]} { set area_chip $a }
    if {$name eq "u_xbar"} { set area_xbar $a }
    if {[regexp {^g_port\[\d+\]\.u_arb$} $name]} {
        set area_arb [expr {$area_arb + $a}]
        incr n_arb
    }
}

# Pior slack de setup: no chip todo e nos caminhos que passam pelos árbitros
proc worst_slack {paths} {
    set s ""
    foreach_in_collection p $paths {
        set v [get_attribute $p slack]
        if {[string is double -strict $v] && ($s eq "" || $v < $s)} { set s $v }
    }
    return $s
}
set slack_chip [worst_slack [get_timing_paths -delay_type max]]
set arbs [get_cells -quiet -hierarchical -filter "is_hierarchical==true && ref_name=~${ARB_NAME}_N_PORTS*"]
set slack_arb ""
if {[sizeof_collection $arbs] > 0} {
    set arb_pins [get_pins -of_objects $arbs]
    set slack_arb [worst_slack [get_timing_paths -delay_type max -through $arb_pins]]
    redirect "$REPORTS_DIR/9_arb_timing.rpt" { report_timing -delay_type max -through $arb_pins -input_pins -nets }
}

if {$area_chip eq "" || $n_arb == 0 || $slack_arb eq ""} {
    puts "ERROR: resultado incompleto: chip=$area_chip arbs=$n_arb slack_arb=$slack_arb"
    exit 1
}
set pct [expr {100.0 * $area_arb / $area_chip}]
set fr [open $::env(RESULTS) a]
puts $fr [format "%d,%s,%d,%.2f,%.2f,%.2f,%s,%.3f,%.3f" $N_PORTS $ARB_NAME $n_arb $area_chip $area_arb $pct $area_xbar $slack_chip $slack_arb]
close $fr
puts ">> $ARB_NAME N=$N_PORTS: chip=$area_chip arbs=$area_arb ($n_arb) slack chip=$slack_chip arb=$slack_arb"
exit 0
