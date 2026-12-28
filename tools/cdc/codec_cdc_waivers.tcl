# Reviewed CDC findings of the standalone codec. Each waiver matches one
# convergence point (or source/destination) from cdc_verbose.rpt and says why
# it is safe. A new finding at another point stays an error.

set CONV_TAGS {CDC_COHERENCY_RECONV_COMB CDC_COHERENCY_RECONV_SEQ CDC_COHERENCY_ASYNCSRCS_RECONV_SEQ}

# waive every convergence tag at the points matching `pattern`
proc waive_conv {name pattern why} {
    global CONV_TAGS
    foreach tag $CONV_TAGS {
        waive_cdc -add ${name}_$tag -tag $tag -filter "ConvergencePoint =~ \"$pattern\"" -comment $why
    }
}
set GRAY_WHY "Gray-coded pointer: one bit changes per step, so its bits can't be skewed into a wrong value"
# ---- async FIFOs: the bits of one Gray pointer meet in the full/empty logic
waive_conv afifo_rx_nchar_ptr "u_rx/u_cdc/u_afifo_nchar/*_next" $GRAY_WHY
waive_conv afifo_rx_tc_ptr "u_rx/u_cdc/u_afifo_tc/*_next" $GRAY_WHY
# the TX read side also meets tx_enable, which only gates reads
waive_conv afifo_tx_ptr "u_tx/u_cdc/u_afifo/*_next" "Gray-coded pointer; tx_enable only gates the reads"

# ---- link monitor: any change of either activity counter is activity
waive_conv rx_activity "u_rx/u_mon/activity" "OR of two Gray counter deltas: a one-cycle skew only delays the activity by one cycle"

# ---- state machine and RX flags. The flags are sticky and independent; the
# only order that matters is got_null before got_fct in Started. During link
# start the partner sends at 10 Mbit/s, so an FCT comes at least 400 ns
# (20 clk_sys cycles) after the NULL, against a sync skew of one cycle.

set FSM_WHY "Sticky RX flags: during start-up (10 Mbit/s) events are at least 20 clk_sys cycles apart, sync skew is one cycle"
waive_conv fsm_next_state  "u_fsm/next_state*"  $FSM_WHY
waive_conv fsm_timer_clear "u_fsm/timer_clear"  $FSM_WHY
waive_conv rx_tick         "u_rx/o_tick"        $FSM_WHY
waive_conv rx_credit_err   "u_rx/u_bufwr/o_rx_credit_err" $FSM_WHY

# ---- TX bit rate: use_run_rate (link_run) rises long after tx_enable and both
# fall together when the link leaves Run
waive_conv tx_bit_en "u_tx/u_en_gen/bit_en*" "link_run rises long after tx_enable; when both fall, a one-cycle skew only affects a bit while TX stops"

# ---- timecode FIFO read straight to o_timecode (first-word fall-through).
# The qualifier, o_tick from the synchronized empty flag, is outside the codec;
# checked where sw_tc_unit samples it in the sw_top run.
waive_cdc -add afifo_tc_read -tag CDC_UNSYNC_DATA \
    -filter "SrcObject =~ \"u_rx/u_cdc/u_afifo_tc/mem*\" && DestObject =~ \"o_timecode*\"" \
    -comment "FWFT read port, qualified by o_tick outside the codec (checked at sw_top)"

# ============================ RDC ============================
# Reset assertion seen at a destination in another reset domain. Only the
# destinations below are safe; everything else stays an error.

# waive RDC_CORRUPT_OBSERVED at the destinations matching `pattern`
proc waive_rdc_dest {name pattern why} {
    waive_cdc -add $name -tag RDC_CORRUPT_OBSERVED -filter "DestObject =~ \"$pattern\"" -comment $why
}

# rst_sys, rst_tx and rst_rx all assert with the global reset (one reset_sync
# per domain); rst_rx also asserts alone, in ErrorReset
waive_rdc_dest rdc_2ff "*/u_2ff_*/sync_ff1*" \
    "Destination is the first flop of a 2-FF synchronizer, built to take a value changing at any time"
waive_rdc_dest rdc_ptr_w "*/u_afifo*/wq1_rgray*" \
    "Destination is the first stage of a pointer synchronizer"
waive_rdc_dest rdc_ptr_r "*/u_afifo*/rq1_wgray*" \
    "Destination is the first stage of a pointer synchronizer"
waive_rdc_dest rdc_gray_cnt "*/u_gray_*/gray_ff1*" \
    "Destination is the first stage of a Gray counter synchronizer"
# FIFO memories have no reset: a slot corrupted by a reset assertion is never
# read, since the reset that hit its write port also resets both pointers
waive_rdc_dest rdc_fifo_mem "*u_afifo*/mem*" \
    "FIFO memory without reset: both pointers are reset by the same reset, so the slot is never read"

waive_cdc -add rdc_buf_mem_data -tag SETUP_RESET_DRIVING_NON_ASYNC_PIN \
    -filter "NonResetInstance =~ \"u_*_buf/mem*\"" \
    -comment "FIFO memory data: content after a reset is never read"
