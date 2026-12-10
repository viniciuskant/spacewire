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

set PDK_MACRO $::env(PDK_MACRO)
set DESIGN codec
set SCRIPTS_DIR "${DC_DIR}/scripts_codec"

source "${SCRIPTS_DIR}/dc_setup.tcl"
set_svf "${OUTPUTS_DIR}/svf/${DESIGN}_netlist.svf"
# Executa os scripts
source "${SCRIPTS_DIR}/read.tcl"
source "${CONSTRAINTS_DIR}/clocks.tcl"
source "${CONSTRAINTS_DIR}/codec.tcl"

spw_clocks::create_clocks i_sys_clk i_tx_clk
spw_codec::constraints "" clk_sys clk_tx i_D i_S o_D o_S
check_timing
spw_codec::impl ""

source "${SCRIPTS_DIR}/compile.tcl"
set_svf -off
# exit
