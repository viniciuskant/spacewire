# Síntese isolada do sw_out_arb e do sw_out_arb_mask (chamado pelo run_dc_arb.sh).
# Mesma biblioteca (setup do PDK), mesmo compile e mesmas margens do fluxo scripts_spw.

set RTL_DIR     $::env(RTL_DIR)
set SETUP_DIR   $::env(SETUP_DIR)
set PDK_MACRO   $::env(PDK_MACRO)
set RUN_DIR     $::env(ARB_RUN_DIR)
set N_LIST      $::env(ARB_N)
set REPORTS_DIR "$RUN_DIR/reports"
set DESIGNS     {sw_out_arb sw_out_arb_mask}
set T_CLK       20.0   ;# 50 MHz, igual ao clk_sys (common/constraints/clocks.tcl)

# no escopo global: os setups usam e definem variáveis globais
switch -exact $PDK_MACRO {
    "SAED90" { source "${SETUP_DIR}/setup_saed90.tcl" }
    "SAED32" { source "${SETUP_DIR}/setup_saed32.tcl" }
    "IHP130" { source "${SETUP_DIR}/setup_ihp.tcl" }
    default  { puts "ERROR: PDK_MACRO inválido: '$PDK_MACRO'"; exit 1 }
}

set_app_var compile_seqmap_propagate_high_effort false
set_app_var enable_recovery_removal_arcs true
set_host_options -max_cores 4

# Clock, entradas e saídas como no topo (clocks.tcl e top.tcl)
proc arb_constraints {} {
    global T_CLK PDK_MACRO
    create_clock -name clk -period $T_CLK [get_ports clk]
    set_clock_uncertainty -setup 0.20 [get_clocks clk]
    set_clock_uncertainty -hold  0.05 [get_clocks clk]
    set_clock_transition  0.10        [get_clocks clk]
    set_false_path -from [get_ports rst_n]

    set ins [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
    set_input_delay  [expr {0.3 * $T_CLK}] -clock clk $ins
    set_output_delay [expr {0.3 * $T_CLK}] -clock clk [all_outputs]
    if {$PDK_MACRO eq "IHP130"} { set_driving_cell -lib_cell BUFJIX1 $ins }
    set_load 0.01 [all_outputs]
}

# Sintetiza um módulo com um N; devolve {área slack}
proc arb_synth {design n} {
    global REPORTS_DIR
    remove_design -designs
    if {![elaborate $design -library WORK -parameters "N_PORTS=$n"]} { error "elaborate" }
    if {![link]} { error "link" }
    arb_constraints

    set_fix_multiple_port_nets -all -buffer_constants
    if {![compile_ultra -no_autoungroup]} { error "compile_ultra" }
    if {![compile_ultra -incremental -no_autoungroup]} { error "compile_ultra -incremental" }

    set tag "${design}_N${n}"
    redirect "$REPORTS_DIR/${tag}_timing.rpt"      { report_timing -delay_type max -max_paths 3 }
    redirect "$REPORTS_DIR/${tag}_qor.rpt"         { report_qor }
    redirect "$REPORTS_DIR/${tag}_constraints.rpt" { report_constraints -all_violators }
    redirect "$REPORTS_DIR/${tag}_check.rpt"       { check_design }
    redirect "$REPORTS_DIR/${tag}_area.rpt"        { report_area }

    # área de células, sem fios
    set f [open "$REPORTS_DIR/${tag}_area.rpt"]
    set txt [read $f]
    close $f
    if {![regexp {Total cell area:\s+([0-9.]+)} $txt -> area]} { error "área não encontrada no report_area" }

    # pior slack entre os grupos de caminhos
    set slack ""
    foreach_in_collection p [get_timing_paths -delay_type max] {
        set s [get_attribute $p slack]
        if {[string is double -strict $s] && ($slack eq "" || $s < $slack)} { set slack $s }
    }
    if {$slack eq ""} { error "nenhum caminho com slack" }
    return [list $area $slack]
}

define_design_lib WORK -path "$RUN_DIR/work/WORK"
if {![analyze -format sverilog -library WORK -define "$PDK_MACRO SYNTHESIS" \
          [list "$RTL_DIR/router/sw_out_arb.sv" "$RTL_DIR/router/sw_out_arb_mask.sv"]]} {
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

# Tabela: área de 1 árbitro; o roteador tem N+1 deles (colunas "total")
set ft [open "$RUN_DIR/tabela.txt" w]
set fc [open "$RUN_DIR/tabela.csv" w]
puts $ft "Área de células em um2 (sem fios), clock de $T_CLK ns; slack em ns; total = (N+1) árbitros"
puts $ft [format "%4s | %12s | %15s | %8s | %12s | %12s | %13s | %13s" \
              N sw_out_arb sw_out_arb_mask "redução" "slack antigo" "slack mask" "total antigo" "total mask"]
puts $fc "N,area_sw_out_arb,area_sw_out_arb_mask,reducao_pct,slack_sw_out_arb,slack_sw_out_arb_mask,total_sw_out_arb,total_sw_out_arb_mask"
foreach n $N_LIST {
    set a $res(sw_out_arb,$n)
    set b $res(sw_out_arb_mask,$n)
    if {$a eq {} || $b eq {}} {
        puts $ft [format "%4d | falhou (procure 'ERROR:' no syn.log)" $n]
        puts $fc "$n,falhou"
        continue
    }
    lassign $a aa as
    lassign $b ba bs
    set red [expr {100.0 * ($aa - $ba) / $aa}]
    set ta  [expr {($n + 1) * $aa}]
    set tb  [expr {($n + 1) * $ba}]
    puts $ft [format "%4d | %12.1f | %15.1f | %7.1f%% | %12.2f | %12.2f | %13.1f | %13.1f" $n $aa $ba $red $as $bs $ta $tb]
    puts $fc [format "%d,%.2f,%.2f,%.2f,%.3f,%.3f,%.2f,%.2f" $n $aa $ba $red $as $bs $ta $tb]
}
close $ft
close $fc
exit 0
