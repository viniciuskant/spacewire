set DC_DIR $::env(DC_DIR)
set SCRIPTS_DIR "${DC_DIR}/scripts_codec"
set PDK_CONFIG $::env(PDK_CONFIG)

remove_design -all

source "${SCRIPTS_DIR}/dc_setup.tcl"

# Executa os scripts
set_svf "${OUTPUTS_DIR}/svf/${DESIGN}_netlist.svf"
source "${SCRIPTS_DIR}/read.tcl"

source "${CONSTRAINTS_DIR}/clocks.tcl"
source "${CONSTRAINTS_DIR}/codec.tcl"

set T_SYS_CLK $spw_clocks::T_SYS_CLK
set T_TX_CLK  $spw_clocks::T_TX_CLK
set T_RX_BIT  $spw_clocks::T_RX_BIT
set T_RX_CLK  $spw_clocks::T_RX_CLK

spw_clocks::create_clocks i_sys_clk i_tx_clk
spw_codec::constraints "" clk_sys clk_tx i_D i_S o_D o_S
check_timing
spw_codec::impl ""
write_sdc -nosplit "${OUTPUTS_DIR}/sdc/mapped.sdc"

source "${SCRIPTS_DIR}/compile.tcl"
set_svf -off

# batch runs exit; DC_INTERACTIVE=1 keeps the dc_shell prompt open
if {![info exists ::env(DC_INTERACTIVE)]} { exit }
