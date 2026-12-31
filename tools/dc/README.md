# QoR Flow

This directory holds the synthesis runs, the QoR comparison flow, and the per-run backup that feeds the comparison.

## Layout

```text
dc/
├── current_run_codec/      latest codec run per variant (symlinks)
├── current_run_spw/        latest spw run per N_PORTS
│   └── N_PORTS_{N}/
├── runs/                   timestamped, immutable run outputs
├── results_qor/            comparison output + backups
│   ├── backup/
│   └── qor/
├── scripts_qor/            compare/view Tcl scripts
├── scripts_codec/          codec synthesis scripts
├── scripts_spw/            spw synthesis scripts
├── run_dc_codec.sh         launch codec synthesis
├── run_dc_spw.sh           launch spw synthesis
└── view_qor.sh             compare + view (see below)
```

## Runs and variants

Runs are named `<recipe>_dft_<variant>`. The `dft_<variant>` suffix corresponds to the `SCAN_SYNC` value. The variant list and the scan exclusion logic are defined in the DFT Tcl block (the `# DFT I` section):

| Variant     | `SCAN_SYNC` | Cells in scan chain                   |
|-------------|-------------|---------------------------------------|
| `dft_all`   | `all`       | All FFs, no exclusion.                |
| `dft_no2ff` | `no2ff`     | All FFs except 2FF CDC synchronizers. |
| `dft_none`  | `none`      | All FFs except every CDC cell.        |

### Configuration (`synth.conf`)

`run_dc_codec.sh` and `run_dc_spw.sh` are controlled entirely by `synth.conf` and take no command-line parameters (`CONF=<file>` points them at another config). Each `*_LIST` variable is one axis of the sweep, and every combination is synthesized. For a single run, leave one element in each list.

| Variable         | Description                  |
|------------------|------------------------------|
| `PORTS_LIST`     | Number of ports (spw only).  |
| `MB_LIST`        | `MB` values to sweep.        |
| `STAGES_LIST`    | `STAGES` values to sweep.    |
| `SG_LIST`        | `SG` values to sweep.        |
| `DFT_LIST`       | DFT setting (`1` = enabled). |
| `N_CHAINS_LIST`  | Number of scan chains.       |
| `SCAN_SYNC_LIST` | Scan variants (table above). |

Launch the sweep:

```bash
./run_dc_codec.sh   # codec
./run_dc_spw.sh     # sw_top
```

### Output

Each run is stored at:

```text
current_run_<design>/<run_name>  ->  runs/<design>/<timestamp>/<run_name>
```

`current_run_*` is a symlink to the most recent timestamped folder. `runs/` is the source of truth and is never overwritten.

### Single interactive run

To run one synthesis and keep the `dcnxt_shell` prompt open afterwards (design loaded, for `report_timing`, `report_delay_calculation`, ...), call `dc_top.tcl` directly with `DC_INTERACTIVE=1`. The sweep scripts never set it, so they still exit at the end. `dc_setup.tcl` reads every variable below from the environment, so none can be missing:

```bash
source setup.sh
export MIN_BITWIDTH=4 NUM_STAGES=1 SG_BITWIDTH=0 DFT=1 SCAN_SYNC=all N_CHAINS=4
export VARIANT=mb4_dft_all_ch4 RUN_NAME=$(date +%Y%m%d_%H%M%S)
mkdir -p $DC_DIR/.tmp && cd $DC_DIR/.tmp
DC_INTERACTIVE=1 dcnxt_shell -topo -f $DC_DIR/scripts_codec/dc_top.tcl
```

- For `sw_top`, also export `N_PORTS` (e.g. `N_PORTS=4`) and use `scripts_spw/dc_top.tcl`.
- `RUN_NAME` must be new on every run: `dc_setup.tcl` stops if the run folder already exists.
- `VARIANT` is only the folder name; use the sweep's naming (`mb<MB>[_s<STAGES>][_sg<SG>][_dft_<SCAN_SYNC>_ch<N_CHAINS>]`) to keep runs comparable.

## QoR generation

`compare_qor_data` collects the `qor_data/` subfolder from each run and writes a side-by-side comparison under `results_qor/qor/...`:

| Folder    | Contents           |
|-----------|--------------------|
| `data/`   | Raw QoR tables     |
| `static/` | Static HTML report |
| `svg/`    | Plots              |

Before comparing, each run folder is copied into `results_qor/backup/<design>/<run_name>/` with `cp -rL` (real directory, symlinks resolved, timestamp-free).

## Viewer

From `dc/`:

```bash
./view_qor.sh codec
./view_qor.sh spw
```

`view_qor.sh` calls `dcnxt_shell -f` on the matching Tcl script in `scripts_qor/`:

- `scripts_qor/view_qor_data_codec.tcl`
- `scripts_qor/view_qor_data_spw.tcl`

Output locations:

- **codec:** `results_qor/qor/codec/`
- **spw:** `results_qor/qor/N${N}_compare/`

## Notes

- The view Tcl scripts must point to `./results_qor/...` (not `./results/...`) for both `out` and `bkp_root`.
- `current_run_*` are symlinks; `backup/` holds real copies. Use `runs/` or `results_qor/backup/` for archival.