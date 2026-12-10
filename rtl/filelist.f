
spw_pkg.sv

common/async_fifo.sv
common/sync_2ff.sv
common/sync_gray.sv
common/fifo.sv
common/reset_sync.sv

codec/tx/cdc_sys_tx.sv
codec/tx/tx_ds_encoder.sv
codec/tx/tx_enable_gen.sv
codec/tx/tx_selector.sv
codec/tx/tx_serializer.sv
codec/tx/tx_spill.sv
codec/tx/tx_timecode_slot.sv
codec/tx/tx.sv

codec/rx/cdc_sys_rx.sv
codec/rx/rx_decoder.sv
codec/rx/rx_ds_fe.sv
codec/rx/rx_link_mon.sv
codec/rx/rx_buffer_wr.sv
codec/rx/rx.sv

codec/credit.sv
codec/state_machine.sv
codec/codec.sv

rmap/rmap_crc8.sv
rmap/RMAP.sv
rmap/coded_port_zero.sv

router/sw_in_ctrl.sv
router/sw_out_arb.sv
router/sw_crossbar.sv
router/sw_tc_unit.sv
router/lookup_arb.sv
router/mem_router.sv

top/sw_top.sv

// SRAM IHP (modelo funcional; sem FUNCTIONAL o modelo usa os sinais atrasados do specify)
+define+FUNCTIONAL
../common/pdk/ihp130/sg13g2_sram/verilog/RM_IHPSG13_2P_256x32_c2_bm_bist.v
../common/pdk/ihp130/sg13g2_sram/verilog/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v
