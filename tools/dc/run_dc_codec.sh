#!/bin/bash

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="${CONF:-${SCRIPT_DIR}/synth.conf}"
if [ ! -f "$CONF" ]; then
    echo "ERROR: arquivo de configuração não encontrado: $CONF" >&2
    exit 1
fi
source "$CONF"

TIME_LOG="${SCRIPT_DIR}/synthesis_times.log"
LOG_DIR="${SCRIPT_DIR}/logs"
TMP_DIR="${DC_DIR}/.tmp"
SCRIPTS_DIR="${DC_DIR}/scripts_codec"

# Timestamp único por invocação: todas as variantes do mesmo sweep compartilham o RUN_NAME.
SWEEP_RUN_NAME="$(date +%Y%m%d_%H%M%S)"

run_synthesis() {
    local MIN_BITWIDTH="$1" NUM_STAGES="$2" SG_BITWIDTH="$3" DFT="$4" SCAN_SYNC="$5" N_CHAINS="$6"

    local VARIANT
    if [ "$MIN_BITWIDTH" = "0" ]; then
        VARIANT="nocg"
    elif [ "$NUM_STAGES" = "1" ]; then
        VARIANT="mb${MIN_BITWIDTH}"
    else
        VARIANT="mb${MIN_BITWIDTH}_s${NUM_STAGES}"
    fi
    [ "$SG_BITWIDTH" != "0" ] && VARIANT="${VARIANT}_sg${SG_BITWIDTH}"
    [ "$DFT" = "1" ] && VARIANT="${VARIANT}_dft_${SCAN_SYNC}_ch${N_CHAINS}"

    export MIN_BITWIDTH NUM_STAGES SG_BITWIDTH DFT SCAN_SYNC VARIANT N_CHAINS
    export RUN_NAME="${SWEEP_RUN_NAME}"

    rm -rf "$TMP_DIR"
    mkdir -p "$TMP_DIR" "$LOG_DIR"

    echo ">> Running Codec Synthesis ${VARIANT} (RUN=${RUN_NAME})..."
    cd "$TMP_DIR" || exit 1

    local log="${LOG_DIR}/syn_codec_${RUN_NAME}_${VARIANT}.log"
    SECONDS=0
    dcnxt_shell -topo -f "$SCRIPTS_DIR/dc_top.tcl" 2>&1 | tee -i "$log"
    local status=${PIPESTATUS[0]}
    local elapsed=$SECONDS

    local result="OK"
    [ "$status" -ne 0 ] && result="FAIL(${status})"

    echo ">> Codec Synthesis ${result} ${VARIANT} (Time: ${elapsed}s)"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | CODEC | MB=${MIN_BITWIDTH} | STAGES=${NUM_STAGES} | SG=${SG_BITWIDTH} | DFT=${DFT} | SYNC=${SCAN_SYNC} | N_CHAINS=${N_CHAINS} | RUN=${RUN_NAME} | ${result} | Time: ${elapsed}s" >> "$TIME_LOG"

    # Post-processing do relatório de área (específico do codec)
    local area_rpt="$DC_DIR/current_run_codec/reports/3_inc_compile_area_full.rpt"
    if [ -f "$area_rpt" ]; then
        grep -v "/" "$area_rpt" | grep -vE "^[[:space:]]+[0-9]" \
            > "$DC_DIR/current_run_codec/reports/3_inc_compile_area_hierarchy.rpt"
    fi

    sleep 5
}

for MB in "${MB_LIST[@]}"; do
    for ST in "${STAGES_LIST[@]}"; do
        # sem clock gating, o número de estágios não importa
        [ "$MB" = "0" ] && [ "$ST" != "1" ] && continue
        for SG in "${SG_LIST[@]}"; do
            for DFT in "${DFT_LIST[@]}"; do
                # sem DFT, N_CHAINS e SCAN_SYNC não têm efeito
                if [ "$DFT" = "1" ]; then
                    SYNCS=("${SCAN_SYNC_LIST[@]}")
                    CHAINS=("${N_CHAINS_LIST[@]}")
                else
                    SYNCS=("all")
                    CHAINS=(1)
                fi

                for SYNC in "${SYNCS[@]}"; do
                    for CHAINS_COUNT in "${CHAINS[@]}"; do
                        run_synthesis "$MB" "$ST" "$SG" "$DFT" "$SYNC" "$CHAINS_COUNT"
                    done
                done
            done
        done
    done
done