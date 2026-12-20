#!/bin/bash

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

TMP_DIR="${DC_DIR}/.tmp"
SCRIPTS_DIR="${DC_DIR}/scripts_spw"

rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

echo ">> Running Synthesis..."
cd "$TMP_DIR"

dcnxt_shell -topo -f "$SCRIPTS_DIR/dc_top.tcl" 2>&1 | tee -i syn.log

sleep 2

grep -v "/" $DC_DIR/current_run_spw/N_PORTS_4/reports/3_inc_compile_area_full.rpt | grep -vE "^[[:space:]]+[0-9]" > $DC_DIR/current_run_spw/N_PORTS_4/reports/3_inc_compile_area_hierarchy.rpt
grep -v "/" $DC_DIR/current_run_spw/N_PORTS_8/reports/3_inc_compile_area_full.rpt | grep -vE "^[[:space:]]+[0-9]" > $DC_DIR/current_run_spw/N_PORTS_8/reports/3_inc_compile_area_hierarchy.rpt
grep -v "/" $DC_DIR/current_run_spw/N_PORTS_16/reports/3_inc_compile_area_full.rpt | grep -vE "^[[:space:]]+[0-9]" > $DC_DIR/current_run_spw/N_PORTS_16/reports/3_inc_compile_area_hierarchy.rpt
grep -v "/" $DC_DIR/current_run_spw/N_PORTS_32/reports/3_inc_compile_area_full.rpt | grep -vE "^[[:space:]]+[0-9]" > $DC_DIR/current_run_spw/N_PORTS_32/reports/3_inc_compile_area_hierarchy.rpt

echo ">> Synthesis Done!"