#!/bin/bash
set -e

if [ -z "$PROJECT_ROOT" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

export TECH_LEF="/pdk/ihp/ihp130/ixc013g2ng_stdcell_rev1.3.2/lef/ixc013g2ng_tech.lef"
export STDCELL_LEF="/pdk/ihp/ihp130/ixc013g2ng_stdcell_rev1.3.2/lef/ixc013g2ng_stdcell_v5p7.lef"
export IOCELL_LEF="/pdk/ihp/ihp130/ixc013g2_iocell_rev1.2.2/lef/ixc013g2_iocell_v5p8.lef"

export OUTPUT_DIR="$PROJECT_ROOT/common/pdk/ihp130"
export BUILD_DIR="$LC_DIR/build"

export MW_LIB_NAME="$OUTPUT_DIR/ihp_sg13g2_mw"
export TF_FILE="$OUTPUT_DIR/ihp_sg13g2_tech.tf"
export NDM_FILE="$OUTPUT_DIR/ihp_sg13g2.ndm"

rm -rf $MW_LIB_NAME
rm -rf $BUILD_DIR

mkdir -p "$OUTPUT_DIR"
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Convert SRAM .lib files to .db
lc_shell -f ../convert_srams.tcl

# Generate Milkyway library and .tf file
Milkyway -tcl -nogui -galaxy -file ../gen_mw_techfile.tcl

# Generate NDM library for Design Compiler
rm -rf stdcell_ws*
rm -rf "$NDM_FILE" 
lm_shell -f ../build_ndm.tcl

echo "Processo finalizado!"
echo "Technology File (.tf) : $TF_FILE"
echo "Biblioteca Milkyway   : $MW_LIB_NAME"
echo "Biblioteca NDM        : $NDM_FILE"