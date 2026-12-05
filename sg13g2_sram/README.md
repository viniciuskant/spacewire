# IHP-Open-PDK SRAMs

These SRAMs were taking from the open-source IHP PDK,
since the cadmicro server PDK doesn't have them.

They use the same SG13G2 process, so they are compatible
with the server's proprietary standard cell library.

## How to use

We need to build the .db files:

- `$ module load lc`
- `cd tools/lc`
- `lc_shell -f convert_srams.tcl`
