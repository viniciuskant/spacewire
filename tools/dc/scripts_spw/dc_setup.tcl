set PROJECT_ROOT $::env(PROJECT_ROOT)

set RTL_DIR $::env(RTL_DIR)
set VERIF_DIR $::env(VERIF_DIR)
set CONSTRAINTS_DIR $::env(CONSTRAINTS_DIR)
set PDK_CONFIG $::env(PDK_CONFIG)
set SETUP_DIR $::env(SETUP_DIR)
set TOOLS_DIR $::env(TOOLS_DIR)

set DC_DIR $::env(DC_DIR)
set FC_DIR $::env(FC_DIR)
set FM_DIR $::env(FM_DIR)
set VCS_DIR $::env(VCS_DIR)

set DFT $::env(DFT)
set N_PORTS $::env(N_PORTS)
set MIN_BITWIDTH $::env(MIN_BITWIDTH)
set NUM_STAGES $::env(NUM_STAGES)
set SG_BITWIDTH $::env(SG_BITWIDTH)
set N_CHAINS $::env(N_CHAINS)

set PDK_MACRO $::env(PDK_MACRO)

set VARIANT  $::env(VARIANT)
set RUN_NAME $::env(RUN_NAME)
set RUN_DIR  "${DC_DIR}/runs/spw_N_PORTS_${N_PORTS}/${RUN_NAME}/${VARIANT}"

set DESIGN sw_top


set REPORTS_DIR  "$RUN_DIR/reports"
set OUTPUTS_DIR  "$RUN_DIR/outputs"
set WORK_DIR  "$RUN_DIR/work"
set SNAPSHOT_DIR "$RUN_DIR/snapshots"
set NETLIST "$OUTPUTS_DIR/netlist"
set SVF "$OUTPUTS_DIR/svf"

set CURRENT_RUN_DIR  "$DC_DIR/current_run_spw/"
set CURRENT_RUN_BASE "$CURRENT_RUN_DIR/N_PORTS_${N_PORTS}"
set CURRENT_RUN      "$CURRENT_RUN_BASE/${VARIANT}"


# Seleciona o setup correspondente ou aborta com erro
switch -exact $PDK_MACRO {
    "SAED90" {
        source "${SETUP_DIR}/setup_saed90.tcl"
    }
    "SAED32" {
        source "${SETUP_DIR}/setup_saed32.tcl"
    }
    "IHP130" {
        source "${SETUP_DIR}/setup_ihp.tcl"
    }
    default {
        puts "ERROR: Invalid PDK_NAME '$current_pdk'."
        puts "Valid options are: 'SAED90', 'SAED32', or 'IHP130'."
        exit 1
    }
}


set_app_var compile_seqmap_propagate_high_effort false
set_app_var enable_recovery_removal_arcs true


if {[file exists $RUN_DIR]} {
    error "RUN directory already exists: $RUN_DIR"
}

foreach dir [list $RUN_DIR $REPORTS_DIR $OUTPUTS_DIR $SNAPSHOT_DIR $NETLIST $SVF $CURRENT_RUN_DIR $CURRENT_RUN_BASE] {
    file mkdir $dir
    puts "Criado: $dir"
}

# remove previous symbolic link
if {[file exists $CURRENT_RUN] || ![catch {file type $CURRENT_RUN}]} {
    file delete $CURRENT_RUN
}

# create new symbolic link
file link -symbolic $CURRENT_RUN $RUN_DIR

set work_path "$WORK_DIR"

if {![file exists $work_path]} {
    file mkdir $work_path
}

# files to backup
file copy "${DC_DIR}/scripts_spw" $SNAPSHOT_DIR/
file copy "${RTL_DIR}"        $SNAPSHOT_DIR/

set_host_options -max_cores 16
report_host_options


puts ""
puts "RUN NAME: $RUN_NAME"
puts "RUN DIR: $RUN_DIR"
puts "REPORTS: $REPORTS_DIR"
puts "OUTPUTS: $OUTPUTS_DIR"
puts "SNAPSHOTS: $SNAPSHOT_DIR"
puts ""