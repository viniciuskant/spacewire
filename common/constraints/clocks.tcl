
namespace eval spw_clocks {
    variable T_SYS_CLK 20
    variable T_TX_CLK 5
    variable T_RX_BIT 5 ;# 200Mbit/s
    variable T_RX_CLK [expr {2 * $T_RX_BIT}] ;# 100MHz

    proc create_clocks {sys_clk_port tx_clk_port} {
        variable T_SYS_CLK
        variable T_TX_CLK
        variable T_RX_BIT
        variable T_RX_CLK

        create_clock -name clk_sys -period $T_SYS_CLK [get_ports $sys_clk_port]
        create_clock -name clk_tx -period $T_TX_CLK [get_ports $tx_clk_port]

        set clks [list clk_sys clk_tx]

        set_clock_uncertainty -setup 0.20 [get_clocks $clks]
        set_clock_uncertainty -hold  0.05 [get_clocks $clks]
        set_clock_transition  0.10        [get_clocks $clks]
    }

}
