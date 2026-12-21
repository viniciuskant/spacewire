#!/bin/bash

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

CDC_DIR="${TOOLS_DIR}/cdc"
TMP_DIR="${CDC_DIR}/.tmp"

rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

echo ">> Running CDC..."
cd "$TMP_DIR"

# GUI=1 opens the activity view at the end
if [ "${GUI:-0}" = "1" ]; then
    CDC_GUI=1 vc_static_shell -gui -f "$CDC_DIR/vc_cdc.tcl" 2>&1 | tee -i cdc.log
else
    vc_static_shell -f "$CDC_DIR/vc_cdc.tcl" 2>&1 | tee -i cdc.log
fi

echo ">> CDC Done! Reports in $TMP_DIR"
