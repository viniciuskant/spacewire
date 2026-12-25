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

`run_synthesis.sh` is controlled entirely by `synth.conf` and takes no command-line parameters. Each `*_LIST` variable is one axis of the sweep, and every combination is synthesized. For a single run, leave one element in each list.

| Variable         | Description                  |
|------------------|------------------------------|
| `PORTS_LIST`     | Number of ports.             |
| `MB_LIST`        | `MB` values to sweep.        |
| `STAGES_LIST`    | `STAGES` values to sweep.    |
| `SG_LIST`        | `SG` values to sweep.        |
| `DFT_LIST`       | DFT setting (`1` = enabled). |
| `N_CHAINS`       | Number of scan chains.       |
| `SCAN_SYNC_LIST` | Scan variants (table above). |

Launch the sweep:

```bash
./run_synthesis.sh
```

### Output

Each run is stored at:

```text
current_run_<design>/<run_name>  ->  runs/<design>/<timestamp>/<run_name>
```

`current_run_*` is a symlink to the most recent timestamped folder. `runs/` is the source of truth and is never overwritten.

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