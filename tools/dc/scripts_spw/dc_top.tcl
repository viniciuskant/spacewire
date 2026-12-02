source "${SCRIPTS_DIR}/dc_setup.tcl"

# Executa os scripts
set_svf "${OUTPUTS_DIR}/svf/${DESIGN}_netlist.svf"
source "${SCRIPTS_DIR}/read.tcl"

source "${CONSTRAINTS_DIR}/spw.tcl"

source "${SCRIPTS_DIR}/compile.tcl"

set_svf -off

# exit
