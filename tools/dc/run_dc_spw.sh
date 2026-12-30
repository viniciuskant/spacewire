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
SCRIPTS_DIR="${DC_DIR}/scripts_spw"

# Timestamp único por invocação: todas as variantes do mesmo sweep compartilham o RUN_NAME.
SWEEP_RUN_NAME="$(date +%Y%m%d_%H%M%S)"

run_synthesis() {
    local N_PORTS="$1" MIN_BITWIDTH="$2" NUM_STAGES="$3" SG_BITWIDTH="$4" DFT="$5" SCAN_SYNC="$6" N_CHAINS="$7"
    local VARIANT

    if [ "$MIN_BITWIDTH" = "0" ]; then
        VARIANT="nocg"
    elif [ "$NUM_STAGES" = "1" ]; then
        VARIANT="mb${MIN_BITWIDTH}"
    else
        VARIANT="mb${MIN_BITWIDTH}_s${NUM_STAGES}_umem_s1"
    fi

    [ "$SG_BITWIDTH" != "0" ] && VARIANT="${VARIANT}_sg${SG_BITWIDTH}"

    [ "$DFT" = "1" ] && VARIANT="${VARIANT}_dft_${SCAN_SYNC}_ch${N_CHAINS}"

    export N_PORTS MIN_BITWIDTH NUM_STAGES SG_BITWIDTH DFT SCAN_SYNC VARIANT N_CHAINS
    export RUN_NAME="${SWEEP_RUN_NAME}"

    rm -rf "$TMP_DIR"
    mkdir -p "$TMP_DIR" "$LOG_DIR"

    echo ">> Running Synthesis N_PORTS=${N_PORTS} ${VARIANT} (RUN=${RUN_NAME})..."
    cd "$TMP_DIR" || exit 1

    local log="${LOG_DIR}/syn_${RUN_NAME}_n${N_PORTS}_${VARIANT}.log"
    SECONDS=0
    dcnxt_shell -topo -f "$SCRIPTS_DIR/dc_top.tcl" 2>&1 | tee -i "$log"
    local status=${PIPESTATUS[0]}
    local elapsed=$SECONDS

    local result="OK"
    [ "$status" -ne 0 ] && result="FAIL(${status})"

    echo ">> Synthesis ${result} N_PORTS=${N_PORTS} ${VARIANT} (Time: ${elapsed}s)"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | N_PORTS=${N_PORTS} | MB=${MIN_BITWIDTH} | STAGES=${NUM_STAGES} | SG=${SG_BITWIDTH} | DFT=${DFT} | SYNC=${SCAN_SYNC} | N_CHAINS=${N_CHAINS} | RUN=${RUN_NAME} | ${result} | Time: ${elapsed}s" >> "$TIME_LOG"
    sleep 5
}
for PORT in "${PORTS_LIST[@]}"; do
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
                            run_synthesis \
                                "$PORT" "$MB" "$ST" "$SG" \
                                "$DFT" "$SYNC" "$CHAINS_COUNT"
                        done
                    done

                done
            done
        done
    done
done
