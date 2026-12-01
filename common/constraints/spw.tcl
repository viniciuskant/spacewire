set T_SYS_CLK 20    ;# 50 MHz
set T_TX_CLK 5      ;# 200 MHz
set T_RX_CLK 10     ;# 100 MHz

set SYS_CLK_PORT clk_sys
set TX_CLK_PORT clk_tx

set RX_CLK_PIN u_rx/u_clk_rec/o_rx_clk
set RX_CLK_N_PIN u_rx/u_clk_rec/o_rx_clk_n

set RX_CLKS {}
set RX_PRIMARY_CLKS {}

create_clock -name clk_sys -period $T_SYS_CLK [get_ports $SYS_CLK_PORT]
create_clock -name clk_tx  -period $T_TX_CLK  [get_ports $TX_CLK_PORT]

# locakliza os pinos de clock RX de forma hierárquica e corresponda 
# aos seus nomes completos
set RX_CODEC_PINS [get_pins -quiet -hierarchical *o_rx_clk*]

# TODO parametrizar isso no futuro
set RX_CODEC_INSTANCES {1 2 3 4}

foreach p $RX_CODEC_INSTANCES {
    set rx_name [format {g_codec[%d].u_codec/%s} $p $RX_CLK_PIN]
    set rx_n_name [format {g_codec[%d].u_codec/%s} $p $RX_CLK_N_PIN]

    set rx_pin_obj ""
    set rx_n_pin_obj ""

    foreach_in_collection pin $RX_CODEC_PINS {
        set pin_name [get_object_name $pin]

        if {$pin_name eq $rx_name && $rx_pin_obj eq ""} {
            set rx_pin_obj $pin
        }

        if {$pin_name eq $rx_n_name && $rx_n_pin_obj eq ""} {
            set rx_n_pin_obj $pin
        }
    }

    # TODO revisar: tentativa de ajustar as constraints para que a STA entenda o caminho do clock reconstituído
    create_clock -name clk_rx_$p -period $T_RX_CLK $rx_pin_obj
    create_generated_clock -name clk_rx_n_$p -source $rx_pin_obj -divide_by 1 -invert $rx_n_pin_obj

    lappend RX_PRIMARY_CLKS clk_rx_$p
    lappend RX_CLKS clk_rx_$p clk_rx_n_$p
}

set RX_CLKS_OBJ [get_clocks -quiet $RX_CLKS]
set RX_PRIMARY_CLKS_OBJ [get_clocks -quiet $RX_PRIMARY_CLKS]

# Removi porque estava dando erro
# set RX_XOR_DELAY 0.15
# set_clock_latency -late  $RX_XOR_DELAY [get_clocks clk_rx]
# set_clock_latency -early $RX_XOR_DELAY [get_clocks clk_rx]

set_clock_uncertainty -setup 0.20 [all_clocks]
set_clock_uncertainty -hold  0.05 [all_clocks]
set_clock_transition  0.10        [all_clocks]

# Each recovered RX clock and its inverted generated clock belong to the
# same group. Different RX ports are asynchronous to one another.
# clk_sys is intentionally excluded from these groups because its CDC
# paths are constrained separately below.

# TODO parametrizar isso no futuro
set_clock_groups -asynchronous \
    -group [get_clocks clk_tx] \
    -group [get_clocks {clk_rx_1 clk_rx_n_1}] \
    -group [get_clocks {clk_rx_2 clk_rx_n_2}] \
    -group [get_clocks {clk_rx_3 clk_rx_n_3}] \
    -group [get_clocks {clk_rx_4 clk_rx_n_4}]

# ========= CDC =============

# Keep the CDC primitives as separate hierarchy (the constraints and CDC
# reviews find them by name) and never merge their flops.
set CDC_DESIGNS [get_designs -quiet {sync_2ff* async_fifo* sync_gray_counter*}]
set_ungroup          $CDC_DESIGNS false
set_register_merging $CDC_DESIGNS false

# Hand-instantiated clock cells: the RX clock recovery (XOR, test mux,
# inverter) and the TX clock-gating cell must not be resized or restructured.
set RX_CLK_REC_CELLS [get_cells -quiet -hierarchical -filter "ref_name =~ *rx_clk_rec*"]
set_dont_touch $RX_CLK_REC_CELLS
set_ungroup $RX_CLK_REC_CELLS false

# TAVA DANDO ERRO
# set_dont_touch [get_cells -quiet u_tx/u_clk_gate/u_icg]      ;# EDIT: ICG instance path


# constrain
set T_SYS_TX [expr {min($T_SYS_CLK, $T_TX_CLK)}]
set T_SYS_RX [expr {min($T_SYS_CLK, $T_RX_CLK)}]

proc cdc_pair {from to limit} {
    set from_clks [get_clocks -quiet $from]
    set to_clks   [get_clocks -quiet $to]

    set_max_delay  $limit -from $from_clks -to $to_clks
    set_false_path -hold -from $from_clks -to $to_clks
}

cdc_pair clk_sys clk_tx $T_SYS_TX
cdc_pair clk_tx clk_sys $T_SYS_TX
cdc_pair $RX_CLKS clk_sys $T_SYS_RX
cdc_pair clk_sys $RX_CLKS $T_SYS_RX

# TODO: testar versão explicita dos constraints da FIFO
# proc cdc_async_fifo {fifo t_ptr t_data} {
#     # Gray pointers: bound bit skew, at most the shorter clock period
#     set_max_delay $t_ptr  -from [get_cells $fifo/wgray_reg*] -to [get_cells $fifo/rq1_wgray_reg*]
#     set_max_delay $t_ptr  -from [get_cells $fifo/rgray_reg*] -to [get_cells $fifo/wq1_rgray_reg*]
#     # storage -> read side: data is stable 2+ destination cycles before use
#     set_max_delay $t_data -from [get_cells $fifo/mem_reg*]
# }

# foreach_in_collection f [get_cells -hier -filter "ref_name =~ async_fifo*"] {
#     set n [get_object_name $f]
#     cdc_async_fifo $n $T_SYS_TX [expr {2 * $T_TX}]   ;# pick per FIFO's clock pair
# }


# run_div only changes when the link is down, so we don't synchronize it.
set RUN_DIV_PORTS [get_ports -quiet run_div_i*]
set_false_path -from $RUN_DIV_PORTS

# RX resets: asserted and released asynchronously
set_false_path -from [get_ports rst_sys_n] -to $RX_CLKS_OBJ

# TODO
# constraint mais pro physical. Ver depois se realmente precisa
# Encontra automaticamente o pino D do PRIMEIRO flip-flop de todos os sincronizadores
#set sync_first_stage_pins [get_pins -hierarchical *sync_2ff*/sync_ff1_reg*/D]

# Aplica restrição de atraso máximo (ex: 1 período do clock de destino) ignorando o skew de clock
# Isso evita que o primeiro FF fique longe demais da lógica de origem e previne metaestabilidade
#if {[sizeof_collection $sync_first_stage_pins] > 0} {
#    set_max_delay -datapath_only -from [all_clocks] -to $sync_first_stage_pins 5.0
#}


# IO
# Só se for o top-level

# portas que n vem do clock do sistema
# IO
# Só se for o top-level

# portas que n vem do clock do sistema
set NOT_SYS_IN [get_ports {
    clk_sys
    clk_tx
    rst_sys_n
    rst_tx_n
    spw_d_i*
    spw_s_i*
    run_div_i*
}]

set SYS_IN [remove_from_collection [all_inputs] $NOT_SYS_IN]

set SYS_OUT [remove_from_collection [all_outputs] [get_ports {
    spw_d_o*
    spw_s_o*
}]]

# Host-side ports: assume 30 % of the cycle is used outside the codec
set_input_delay [expr {0.3 * $T_SYS_CLK}] -clock clk_sys $SYS_IN
set_output_delay [expr {0.3 * $T_SYS_CLK}] -clock clk_sys $SYS_OUT

# Synchronized TX reset arrives from a flop on clk_tx (reset_sync at the top)
set_input_delay [expr {0.3 * $T_TX_CLK}] -clock clk_tx [get_ports rst_tx_n]

# Line outputs: straight from the D/S flops to the pads
set_output_delay 1.0 -clock clk_tx [get_ports {spw_d_o* spw_s_o*}]

# TODO
# set_driving_cell -lib_cell $DRIVE_CELL -pin $DRIVE_PIN \
#                  [remove_from_collection [all_inputs] [get_ports {i_sys_clk i_tx_clk}]]
# set_load [load_of $LOAD_PIN] [all_outputs]


# Data-Strobe input
set RX_CAP_FLOPS [get_cells -quiet -hierarchical -filter "full_name =~ *g_codec*/*u_rx/u_cap/d_*_reg*"]

# Recovered clock uncertainty
# TODO: verificar valores de acordo com o cabo e especificação dos outros
# Example budget at 200 Mbit/s; replace with your link's numbers
set RX_SKEW_EXT 0.8   ;# far-end skew + cable + receiver, D vs S
set RX_JITTER   0.3
set RX_UNC [expr {$RX_SKEW_EXT + $RX_JITTER}]

set_clock_uncertainty -setup $RX_UNC $RX_CLKS_OBJ
set_clock_uncertainty -hold  $RX_UNC $RX_CLKS_OBJ


# Perguntas a se fazer:
#   * o sinal d e s vão chegar diretamente da parte analógica, sem passar por um "lógica digital"?
