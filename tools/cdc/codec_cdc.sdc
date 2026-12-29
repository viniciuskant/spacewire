# CDC setup for the standalone codec: clocks and port domains only.
# Timing and implementation constraints live in common/constraints (DC).

create_clock -name clk_sys -period 20 [get_ports i_sys_clk]
create_clock -name clk_tx  -period 5  [get_ports i_tx_clk]
# recovered clock: starts at the BUF output, as in ds_rx_fe.tcl
create_clock -name rx_clk  -period 10 [get_pins u_rx/u_fe/u_buf/Q]
set_clock_groups -asynchronous -group clk_sys -group clk_tx -group rx_clk

# functional mode: the test-mode muxes pick the recovered clock (u_clk_mux
# in rx_ds_fe) and the functional RX reset (rx_rstn_func in rx)
set_case_analysis 0 [get_ports i_test_mode]

# port domains
set NOT_SYS [get_ports {i_sys_clk i_tx_clk i_tx_rstn i_D i_S i_run_div* i_test_mode i_test_clk}]
set_input_delay  0 -clock clk_sys [remove_from_collection [all_inputs] $NOT_SYS]
set_input_delay  0 -clock clk_tx  [get_ports i_tx_rstn]
# D is launched by the bit event, on both edges
set_input_delay  0 -clock rx_clk  [get_ports i_D]
set_input_delay  0 -clock rx_clk -clock_fall -add_delay [get_ports i_D]
# i_S only feeds the XOR (clock path): no data domain
# i_run_div: quasi-static, declared in vc_cdc.tcl

set_output_delay 0 -clock clk_tx  [get_ports {o_D o_S}]
set_output_delay 0 -clock clk_sys [remove_from_collection [all_outputs] [get_ports {o_D o_S}]]
