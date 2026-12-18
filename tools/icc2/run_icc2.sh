#!/bin/bash

set -o pipefail

if [ -z "${PROJECT_ROOT:-}" ] || [ -z "${ICC2_DIR:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

WORK_DIR="${ICC2_DIR}/work"
FLOORPLAN_SCRIPT="${ICC2_DIR}/open_floorplan.tcl"

rm -rf "$WORK_DIR" 2>/dev/null
mkdir -p "$WORK_DIR" 

echo ">> Running Floorplan..."

cd "$WORK_DIR"

icc2_shell -f "$FLOORPLAN_SCRIPT" 2>&1 | tee -i floorplan.log

STATUS=${PIPESTATUS[0]}

if [ "$STATUS" -ne 0 ]; then
    echo "ERROR: Floorplan failed (exit code: $STATUS)" >&2
    exit "$STATUS"
fi

echo ">> Floorplan Done!"
