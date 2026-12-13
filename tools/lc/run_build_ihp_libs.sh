#!/bin/bash
set -e

if [ -z "$PROJECT_ROOT" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

# PDK SETUP
export PDK_BASE="/pdk/ihp/ihp130"
export OUTPUT_DIR="$PROJECT_ROOT/common/pdk/ihp130"
export SRAM_BASE="$PROJECT_ROOT/common/pdk/ihp130/sg13g2_sram"

# TECHNOLOGY / STANDARD CELL / IO LEFS
export TECH_LEF="$PDK_BASE/ixc013g2ng_stdcell/lef/ixc013g2ng_tech.lef"
export STDCELL_LEF="$PDK_BASE/ixc013g2ng_stdcell/lef/ixc013g2ng_stdcell_v5p7.lef"
export IOCELL_LEF="$PDK_BASE/ixc013g2_iocell/lef/ixc013g2_iocell_v5p8.lef"
export STDCELL_DB="$PDK_BASE/ixc013g2ng_stdcell/db/ixc013g2ng_stdcell_slow_1p08V_125C.db" # TODO tem que seguir o do setup

# SRAM CONFIGURATION
# Somente macros utilizados pelo projeto
export SRAM_MACROS="RM_IHPSG13_2P_256x32_c2_bm_bist"
export SRAM_LEF_DIR="$SRAM_BASE/lef"
export SRAM_DB_DIR="$SRAM_BASE/db"

# BUILD DIRECTORIES
export BUILD_DIR="$LC_DIR/build"

# MILKYWAY
export MW_LIB_NAME="$OUTPUT_DIR/ihp_sg13g2_mw"
export SRAM_MW_LIB="$SRAM_BASE/sram_mw"

# TECHNOLOGY FILE
export TF_FILE="$OUTPUT_DIR/ihp_sg13g2_tech.tf"

# STANDARD CELL NDM
export NDM_DIR="$OUTPUT_DIR/ihp_sg13g2_ndm"

# SRAM NDM
export SRAM_NDM_DIR="$OUTPUT_DIR/ihp_sg13g2_sram_ndm"

# VALIDATION

for f in "$TECH_LEF" "$STDCELL_LEF" "$IOCELL_LEF"; do
    if [ ! -f "$f" ]; then
        echo "ERROR: Arquivo não encontrado: $f" >&2
        exit 1
    fi
done

for macro in $SRAM_MACROS; do

    lef="$SRAM_LEF_DIR/${macro}.lef"

    if [ ! -f "$lef" ]; then
        echo "ERROR: SRAM LEF não encontrado: $lef" >&2
        exit 1
    fi

    echo "SRAM configurada: $macro"

done


if [ -n "$MW_LIB_NAME" ] && [ -d "$MW_LIB_NAME" ]; then
    rm -rf -- "$MW_LIB_NAME"
fi

if [ -n "$BUILD_DIR" ] && [ -d "$BUILD_DIR" ]; then
    rm -rf -- "$BUILD_DIR"
fi

mkdir -p "$OUTPUT_DIR"
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Convert SRAM .lib files to .db
lc_shell -f ../convert_srams.tcl

# ####################################################################################
# ####################################################################################


# Generate Milkyway library and .tf file
Milkyway -tcl -nogui -galaxy -file ../gen_mw_techfile.tcl


Milkyway -tcl -nogui -galaxy -file ../gen_mw_sram.tcl

# ####################################################################################
# ####################################################################################

# Generate NDM library for Standard Cells + IO
rm -rf stdcell_ws*
rm -rf "$NDM_DIR"
icc2_lm_shell -f ../build_ndm.tcl


# Generate NDM library for SRAM
rm -rf sram_ws*
rm -rf "$SRAM_NDM_DIR"
icc2_lm_shell -f ../build_ndm_sram.tcl


echo ""
echo "SRAM_MACROS  : $SRAM_MACROS"
echo "SRAM_LEF_DIR : $SRAM_LEF_DIR"
echo "SRAM_DB_DIR  : $SRAM_DB_DIR"
echo "TF_FILE      : $TF_FILE""