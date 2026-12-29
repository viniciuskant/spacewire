# Spacewire
Development of a SpaceWire router in SystemVerilog, with a verification environment to validate its functionality. The project covers routing, arbitration, crossbar switching, and flow control, as well as Low Power Design techniques such as clock gating and voltage islands to reduce energy consumption.

## Clone

```bash
git clone https://github.com/viniciuskant/spacewire.git
```

## Setup

Load the environment variables from the project root before running any flow:

```bash
source setup.sh
```

### IHP130 Library Setup

The design targets the IHP130 PDK. The topographical synthesis flow requires pre-generated physical libraries: the physical database (NDM), the technology file (`.tf`), and the SRAM `.lib` files converted to `.db`.

Run the generation script once (or whenever the PDK is updated):

```bash
cd ./tools/lc/
./build_ihp_libs.sh
```

## Simulation (SAIF)

**Run the simulation before synthesis** to generate the SAIF switching activity file:

```bash
make -C tools/vcs router N_PORTS=4 TEST=router_random_test SAIF=1
```

This is just an example. Other flags are available; see `tools/vcs/Makefile`.

## Synthesis

```bash
./tools/dc/run_dc_spw.sh     # router
./tools/dc/run_dc_codec.sh   # codec
```

### Configuration

All synthesis settings are centralized in `tools/dc/synth.conf`, shared by both scripts. Each list is one axis of the sweep, and the scripts run the valid combinations.

| Variable | Description |
|---|---|
| `PORTS_LIST` | Number of ports (router only) |
| `MB_LIST` | Clock gating minimum bitwidth (`0` disables clock gating) |
| `STAGES_LIST` | Number of clock gating stages |
| `SG_LIST` | Self-gating bitwidth (`0` disables self-gating) |
| `DFT_LIST` | DFT disabled (`0`) or enabled (`1`) |
| `SCAN_SYNC_LIST` | Scan synchronization modes (used only when DFT is enabled) |

To use another configuration file:

```bash
CONF=/path/to/other.conf ./tools/dc/run_dc_spw.sh
```

> **Warning:** do not use self-gating together with DFT. It silently breaks the DFT flow. Keep `SG_LIST=(0)` whenever `DFT_LIST` contains `1`.

Logs are saved in `tools/dc/logs/`, and run times and status in `tools/dc/synthesis_times.log`.


## Evaluating Results

Use `view_qor.sh` to compare the QoR of different synthesis runs. Run it from `tools/dc`, since the Tcl scripts use relative paths:

```bash
cd tools/dc
./view_qor.sh codec   # or: ./view_qor.sh spw
```

Before running it, set the variants you want to compare in the `runs` list of `scripts_qor/view_qor_data_<codec|spw>.tcl`:

```tcl
set runs [list mb4_s2_dft_no2ff mb4_s2_dft_none]
```

Each name must match a directory in `current_run_<codec|spw>/` that contains a `qor_data` folder.

The script compares the runs with `compare_qor_data` and opens the result with `view_qor_data`. The comparison is saved in `results_qor/qor/<codec|spw>/`, and a copy of the selected runs is kept in `results_qor/backup/<codec|spw>/` (an existing copy with the same name is overwritten).

Detailed reports for each run are in its `reports/` directory.