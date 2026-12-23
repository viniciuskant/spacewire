#!/bin/bash

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TIME_LOG="${SCRIPT_DIR}/synthesis_times.log"
TMP_DIR="${DC_DIR}/.tmp"
SCRIPTS_DIR="${DC_DIR}/scripts_spw"

# Timestamp único por invocação do bash: todas as variantes do mesmo sweep compartilham o mesmo RUN_NAME.
SWEEP_RUN_NAME="$(date +%Y%m%d_%H%M%S)"

run_synthesis() {
    export N_PORTS="$1"
    export MIN_BITWIDTH="${2:-4}"
    if [ "$MIN_BITWIDTH" = "0" ]; then
        export VARIANT="nocg"
    else
        export VARIANT="mb${MIN_BITWIDTH}"
    fi
    export RUN_NAME="${SWEEP_RUN_NAME}"

    rm -rf "$TMP_DIR"
    mkdir -p "$TMP_DIR"

    echo ">> Running Synthesis for N_PORTS=${N_PORTS} (MIN_BITWIDTH=${MIN_BITWIDTH}, RUN=${RUN_NAME})..."
    cd "$TMP_DIR" || exit 1

    SECONDS=0
    dcnxt_shell -topo -f "$SCRIPTS_DIR/dc_top.tcl" 2>&1 \
        | tee -i "syn_${RUN_NAME}_n${N_PORTS}_mb${MIN_BITWIDTH}.log"
    ELAPSED=$SECONDS

    echo ">> Synthesis Done for N_PORTS=${N_PORTS} MIN_BITWIDTH=${MIN_BITWIDTH}! (Time: ${ELAPSED}s)"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | N_PORTS=${N_PORTS} | MB=${MIN_BITWIDTH} | RUN=${RUN_NAME} | Time: ${ELAPSED}s" >> "$TIME_LOG"
}

ARG="${1:-4}"
MB_ARG="${2:-4}"

if [ "$ARG" == "all" ]; then
    PORTS_LIST=(4 8 16 31)
    MB_LIST=(0 2 3 4 5)
    for PORT in "${PORTS_LIST[@]}"; do
        for MB in "${MB_LIST[@]}"; do
            run_synthesis "$PORT" "$MB"
            sleep 5
        done
    done
elif [ "$ARG" == "sweep_mb" ]; then
    N_PORTS_FIXO="${2:-4}"
    for MB in 0 2 3 4 5; do
        run_synthesis "$N_PORTS_FIXO" "$MB"
        sleep 5
    done
else
    run_synthesis "$ARG" "$MB_ARG"
fi