# Spacewire
Development of a SpaceWire router in SystemVerilog, with a verification environment to validate its functionality. The project covers routing, arbitration, crossbar switching, and flow control, as well as Low Power Design techniques such as clock gating and voltage islands to reduce energy consumption.

## Clone

This repository uses Git submodules (the PDK libraries are kept in a separate `saed90` repository). To clone everything at once, including the submodules:

```bash
git clone --recurse-submodules https://github.com/viniciuskant/spacewire.git
```

If you already cloned the repository without `--recurse-submodules`, the submodule folders will be empty. Run `git submodule update --init --recursive` from the repository root to fetch their contents.

### IHP130 Library Setup

For the IHP130 PDK, the topographical synthesis flow requires pre-generated physical libraries. Before running the synthesis, you must generate the physical database (NDM), the technology file (`.tf`), and convert the SRAM `.lib` files to `.db`.

Run the library generation script once (or whenever the PDK is updated):

```bash
source setup.sh
./tools/lc/build_ihp_libs.sh
```

## Synthesis

The design can be synthesized for different PDKs. To select a technology, define the `PDK_MACRO` environment variable in your `setup.sh` script (or export it directly in your terminal):

```bash
export PDK_MACRO=SAED32   # Options: SAED32, SAED90, or IHP130
```