# Síntese isolada das variantes do árbitro de saída (chamado pelo run_dc_arb.sh), cada uma sozinha, para vários N.
# Mesma biblioteca de células do setup_ihp.tcl, mesmas restrições do topo e mesmo compile do scripts_spw/compile.tcl,
# em modo comum (sem -spg/topográfico): não usa create_lib, .tf, NDM nem .db de SRAM.

set RTL_DIR     $::env(RTL_DIR)
set PDK_MACRO   $::env(PDK_MACRO)
set RUN_DIR     $::env(ARB_RUN_DIR)
set N_LIST      $::env(ARB_N)
set DESIGNS     $::env(ARB_MODS)
set REPORTS_DIR "$RUN_DIR/reports"
set T_CLK       20.0   ;# 50 MHz, igual ao clk_sys (common/constraints/clocks.tcl)
set REF         sw_out_arb

# Biblioteca: só as células padrão do setup_ihp.tcl (pior caso para setup, melhor para hold)
if {$PDK_MACRO ne "IHP130"} {
    puts "ERROR: arb.tcl só tem a biblioteca do IHP130 (PDK_MACRO='$PDK_MACRO')"
    exit 1
}
set PDK_BASE     "/pdk/ihp/ihp130"
set STD_LIB_PATH "$PDK_BASE/ixc013g2ng_stdcell/db"
set target_library    "$STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db"
set synthetic_library "dw_foundation.sldb"
set_app_var search_path  [concat $search_path "." $STD_LIB_PATH]
set_app_var link_library "* $target_library $synthetic_library"
set_min_library "$STD_LIB_PATH/ixc013g2ng_stdcell_slow_1p08V_125C.db" \
    -min_version "$STD_LIB_PATH/ixc013g2ng_stdcell_fast_1p32V_m40C.db"

set_app_var compile_seqmap_propagate_high_effort false
set_app_var enable_recovery_removal_arcs true
set_host_options -max_cores 4

# Clock, entradas e saídas como no topo (clocks.tcl e top.tcl)
proc arb_constraints {} {
    global T_CLK
    create_clock -name clk -period $T_CLK [get_ports clk]
    set_clock_uncertainty -setup 0.20 [get_clocks clk]
    set_clock_uncertainty -hold  0.05 [get_clocks clk]
    set_clock_transition  0.10        [get_clocks clk]
    set_false_path -from [get_ports rst_n]

    set ins [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
    set_input_delay  [expr {0.3 * $T_CLK}] -clock clk $ins
    set_driving_cell -lib_cell BUFJIX1 $ins
    set_output_delay [expr {0.3 * $T_CLK}] -clock clk [all_outputs]
    set_load 0.01 [all_outputs]
}

# Valor de uma linha do report_area ("Combinational area: 123.4")
proc area_field {txt label} {
    if {![regexp "$label:\\s+(\[0-9.\]+)" $txt -> v]} { error "'$label' não encontrado no report_area" }
    return $v
}

# Sintetiza um módulo com um N; devolve {área comb seq flops slack}
proc arb_synth {design n} {
    global REPORTS_DIR
    remove_design -designs
    # o elaborate já deixa o projeto novo (sw_out_arb_N_PORTS<n>) como current_design
    if {![elaborate $design -library WORK -parameters "N_PORTS=$n"]} { error "elaborate" }
    if {![link]} { error "link" }
    arb_constraints

    # mesmo compile do scripts_spw/compile.tcl, sem -spg
    set_fix_multiple_port_nets -all -buffer_constants
    set compile_ultra_ungroup_dw false
    set_clock_gating_style -sequential_cell latch -control_point before \
        -minimum_bitwidth 4 -positive_edge_logic {integrated}
    if {![compile_ultra -no_autoungroup -gate_clock]} { error "compile_ultra" }
    if {![compile_ultra -incremental -no_autoungroup]} { error "compile_ultra -incremental" }

    set tag "${design}_N${n}"
    redirect "$REPORTS_DIR/${tag}_timing.rpt"      { report_timing -delay_type max -max_paths 3 }
    redirect "$REPORTS_DIR/${tag}_qor.rpt"         { report_qor }
    redirect "$REPORTS_DIR/${tag}_constraints.rpt" { report_constraints -all_violators }
    redirect "$REPORTS_DIR/${tag}_check.rpt"       { check_design }
    redirect "$REPORTS_DIR/${tag}_gating.rpt"      { report_clock_gating }
    redirect "$REPORTS_DIR/${tag}_area.rpt"        { report_area }

    # área de células, sem fios
    set f [open "$REPORTS_DIR/${tag}_area.rpt"]
    set txt [read $f]
    close $f
    set area [area_field $txt "Total cell area"]
    set comb [area_field $txt "Combinational area"]
    set seq  [area_field $txt "Noncombinational area"]

    # flip-flops (sem as células de clock gating)
    set flops [sizeof_collection [all_registers -edge_triggered]]

    # pior slack entre os grupos de caminhos
    set slack ""
    foreach_in_collection p [get_timing_paths -delay_type max] {
        set s [get_attribute $p slack]
        if {[string is double -strict $s] && ($slack eq "" || $s < $slack)} { set slack $s }
    }
    if {$slack eq ""} { error "nenhum caminho com slack" }
    return [list $area $comb $seq $flops $slack]
}

define_design_lib WORK -path "$RUN_DIR/work/WORK"
set files {}
foreach d $DESIGNS { lappend files "$RTL_DIR/router/$d.sv" }
if {![analyze -format sverilog -library WORK -define "$PDK_MACRO SYNTHESIS" $files]} {
    puts "ERROR: analyze falhou"
    exit 1
}

foreach n $N_LIST {
    foreach d $DESIGNS {
        puts "=== $d N=$n"
        if {[catch {arb_synth $d $n} r]} {
            puts "ERROR: $d N=$n: $r"
            set res($d,$n) {}
        } else {
            set res($d,$n) $r
        }
    }
}

# Tabela única variante x N; o roteador tem N+1 árbitros (coluna "total")
set ft [open "$RUN_DIR/tabela.txt" w]
set fc [open "$RUN_DIR/tabela.csv" w]
puts $ft "Área de células em um2 (sem fios), clock de $T_CLK ns; slack em ns; total = (N+1) árbitros; vs $REF = área / área do $REF no mesmo N"
puts $ft [format "%4s | %-16s | %10s | %12s | %9s | %9s | %5s | %7s | %8s" \
              N variante "área" "total N+1" comb seq flops slack "vs $REF"]
puts $fc "N,variante,area_um2,area_total_um2,area_comb_um2,area_seq_um2,flops,slack_ns,razao_vs_$REF"
foreach n $N_LIST {
    set ref_area ""
    if {[info exists res($REF,$n)] && $res($REF,$n) ne {}} { set ref_area [lindex $res($REF,$n) 0] }
    foreach d $DESIGNS {
        if {$res($d,$n) eq {}} {
            puts $ft [format "%4d | %-16s | falhou (procure 'ERROR: $d N=$n' no syn.log)" $n $d]
            puts $fc "$n,$d,falhou,,,,,,"
            continue
        }
        lassign $res($d,$n) a c s f sl
        set tot [expr {($n + 1) * $a}]
        set rel "-"
        if {$ref_area ne ""} { set rel [format "%.2f" [expr {$a / $ref_area}]] }
        puts $ft [format "%4d | %-16s | %10.1f | %12.1f | %9.1f | %9.1f | %5d | %7.2f | %8s" $n $d $a $tot $c $s $f $sl $rel]
        puts $fc [format "%d,%s,%.2f,%.2f,%.2f,%.2f,%d,%.3f,%s" $n $d $a $tot $c $s $f $sl $rel]
    }
}
close $ft
close $fc
exit 0
