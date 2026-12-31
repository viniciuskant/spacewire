# TODO

## Synthesis constraints (next DC run)

- [ ] **RX clock source latency** (`common/constraints/ds_rx_fe.tcl`). The 0.61/1.20 ns
      `set_clock_latency -source` values are the old pad -> `u_xor` -> `u_buf/Q` estimates
      (0.30/0.45, made before `u_clk_mux` was added) plus the `DLY1JIX1` datasheet delay. Replace
      them with measured cell delays (`report_delay_calculation` on `u_xor`, `u_dly`, `u_clk_mux`
      IN0 -> Q and `u_buf`) plus a pad estimate: `-early` from the fast corner, `-late` from the slow one.
      `-early` sets the condition 1 margin.
- [ ] **Condition 1 margin and delay cell** (`rtl/codec/rx/rx_ds_fe.sv`). Read the slack of
      `report_timing -from [get_ports {i_D[1]}] -to [get_pins $fe/d_pos_reg/D]` (and `d_neg_reg`)
      with `-path_type full_clock_expanded`. `DLY1JIX1` (`u_dly`, between `u_xor` and `u_clk_mux`)
      was added from datasheet estimates (fast 0.31-0.34 ns, slow 0.75 ns): confirm the margin, and
      remove it if the slack is comfortable without it, or check condition 2 if it is too long. Bounds: L_D > d + t_setup (fast corner) and
      max(L_D, L_S) + t_hold < d + T_bit - skew (about 2.7 ns).
- [ ] **D/S output window** (`common/constraints/codec.tcl`). The checked window is
      [`t_min` + 0.05, `t_max` - 0.20] = [0.15, 0.60] ns after the clock uncertainty. `t_max` was
      raised from 0.5 to 0.8 ns because the output flop alone takes 0.49 ns. Confirm the latest
      `o_D`/`o_S` arrival (`report_timing -to [get_ports {o_D* o_S*}] -delay_type max`) is below 0.60 ns.
- [ ] **`max_fanout`**: 266 nets at fanout 10 against the library default of 8. Either
      `set_max_fanout 16 [current_design]` in `top.tcl` or leave it to DC/P&R buffering.
- [ ] **`check_timing`**: review its output. `i_S[*]` without input delay is expected
      (S only feeds the XOR, i.e. the clock path).
- [ ] Re-run the standalone codec flow (`tools/dc/run_dc_codec.sh`) after the
      `create_clocks` / `T_RX_CLK` fixes.

## Physical design / sign-off

- [ ] **SRAM hold** (`u_mem/u_sram` `A_DIN`, `A_ADDR`, `B_ADDR`, about -0.12 ns) and
      **SRAM address max transition** (0.66 vs 0.60 ns): fix in P&R. The SRAM `.db` comes from
      the open PDK with different trip points (`TIM-164`), so the numbers are approximate.
- [ ] **Hold fixing** in P&R with propagated clocks (not in DC).
- [ ] **RX clock tree**: keep the net after `u_buf` free of `dont_touch` so CTS can
      buffer it; place `d_pos`/`d_neg` next to `u_xor`/`u_buf`; check conditions 1-3 with
      propagated clocks after CTS (the clock tree latency counts toward L_D).
- [ ] **Falling-edge flops**: the library has no negative-edge flop (`OPT-1231`), so
      `d_neg` and the falling-edge counters get a clock inverter. Check conditions 1 and 2
      for `d_neg` after CTS.
- [ ] **D/S window after CTS**: move `t_min`/`t_max` later by the `clk_tx` tree latency.
- [ ] **Topographical mode**: needs the IHP tech file (`.tf`), physical cell libraries
      (NDM or Milkyway) for the standard cells, I/O cells and SRAM, and TLU+ files.
      Check the server PDK under `/pdk/ihp/ihp130/`. The SRAM LEF (`sg13g2_sram/lef`)
      comes from the open PDK; check its layer names against the server tech file.

## Verification

- [ ] **CDC lint** with VC SpyGlass CDC (`vc_static_shell`): `check_cdc` / `check_rdc`
      with a clocks-only SDC. Expected waivers: `i_run_div` (quasi-static) and the RX
      reset (asynchronous by design).
- [ ] **Formal property checking** (VC Formal) of the codec assertion blocks, e.g.
      `rtl/codec/rx/rx_link_mon.sv`.
- [ ] Run `tools/vcs/run_router_vcs.sh` with the new cell models and without `SYNTHESIS`.
- [ ] `LINT-33` in `rx`: `cdc_sys_timecode_valid` feeds `i_sys_timecode_read`. Confirm it is
      intended. (The other half, `i_sys_rstn` driving both `i_rx_hard_rstn` and `i_sys_rstn` of
      `u_cdc`, is gone: RDC found the hard reset split the RX FIFO pointers, so `i_rx_hard_rstn`
      was removed and the RX FIFOs and counters use `rx_rstn` on both sides.)

## RTL (from `spec.adoc` implementation status)

- [x] `ROUTE_ERR` in the port words (`err_route` from `sw_in_ctrl` is not connected yet).
- [x] `TIME_CODE` (0x104) from `sw_tc_unit` `tc_reg_o`, and the other live/constant
      router registers (0x100, 0x101, 0x103, 0x105).
- [x] The remaining _[RTL pending]_ items listed in `spec.adoc`, section "Implementation status".
