#!/bin/bash
# Uso (SG = MIN_BITWIDTH do self-gating; 0 = desligado):
#   ./run_synthesis.sh [N_PORTS] [MB] [STAGES] [SG]         uma síntese (padrão: 4 4 2 0)
#   ./run_synthesis.sh sweep_sg [N_PORTS] [MB] [STAGES]     varre o self-gating
#   ./run_synthesis.sh sweep_stages [N_PORTS] [MB] [SG]     compara 1 e 2 estágios
#   ./run_synthesis.sh sweep_mb [N_PORTS] [STAGES] [SG]     varre MIN_BITWIDTH
#   ./run_synthesis.sh all                                  portas x MB x estágios x SG_LIST_ALL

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
    export NUM_STAGES="${3:-2}"
    export SG_BITWIDTH="${4:-0}"
    if [ "$MIN_BITWIDTH" = "0" ]; then
        export VARIANT="nocg"
    elif [ "$NUM_STAGES" = "1" ]; then
        export VARIANT="mb${MIN_BITWIDTH}"
    else
        export VARIANT="mb${MIN_BITWIDTH}_s${NUM_STAGES}"
    fi
    [ "$SG_BITWIDTH" != "0" ] && VARIANT="${VARIANT}_sg${SG_BITWIDTH}"
    export RUN_NAME="${SWEEP_RUN_NAME}"

    rm -rf "$TMP_DIR"
    mkdir -p "$TMP_DIR"

    echo ">> Running Synthesis for N_PORTS=${N_PORTS} (MIN_BITWIDTH=${MIN_BITWIDTH}, NUM_STAGES=${NUM_STAGES}, SG=${SG_BITWIDTH}, RUN=${RUN_NAME})..."
    cd "$TMP_DIR" || exit 1

    SECONDS=0
    dcnxt_shell -topo -f "$SCRIPTS_DIR/dc_top.tcl" 2>&1 \
        | tee -i "syn_${RUN_NAME}_n${N_PORTS}_${VARIANT}.log"
    local status=${PIPESTATUS[0]}
    ELAPSED=$SECONDS

    # O log fica em TMP_DIR, que é apagado na próxima execução
    mkdir -p "${SCRIPT_DIR}/logs"
    cp "syn_${RUN_NAME}_n${N_PORTS}_${VARIANT}.log" "${SCRIPT_DIR}/logs/"

    local result="OK"
    [ "$status" -ne 0 ] && result="FAIL(${status})"

    echo ">> Synthesis ${result} for N_PORTS=${N_PORTS} ${VARIANT}! (Time: ${ELAPSED}s)"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | N_PORTS=${N_PORTS} | MB=${MIN_BITWIDTH} | STAGES=${NUM_STAGES} | SG=${SG_BITWIDTH} | RUN=${RUN_NAME} | ${result} | Time: ${ELAPSED}s" >> "$TIME_LOG"
}

## Até o momento aparentemente a melhor config está em:
# SG 3 (testar valores entre 0 e 3, o testes anteriores foram 0, 3, 4 e 8)
# MB 4
# STAGE 2
# Foram testados apenas para PORT = 4

STAGES_LIST=(1 2)
MB_LIST=(0 2 3 4 5)
PORTS_LIST=(4 8 16 31)
SG_LIST=(0 3 4 8)
SG_LIST_ALL=(0)      # ex.: (0 4) dobra o número de sínteses do "all"

ARG="${1:-4}"

case "$ARG" in
    all)
        for PORT in "${PORTS_LIST[@]}"; do
            for MB in "${MB_LIST[@]}"; do
                for ST in "${STAGES_LIST[@]}"; do
                    # sem clock gating, o número de estágios não importa
                    [ "$MB" = "0" ] && [ "$ST" != "1" ] && continue
                    for SG in "${SG_LIST_ALL[@]}"; do
                        run_synthesis "$PORT" "$MB" "$ST" "$SG"
                        sleep 5
                    done
                done
            done
        done
        ;;
    sweep_sg)
        for SG in "${SG_LIST[@]}"; do
            run_synthesis "${2:-4}" "${3:-4}" "${4:-1}" "$SG"
            sleep 5
        done
        ;;
    sweep_stages)
        for ST in "${STAGES_LIST[@]}"; do
            run_synthesis "${2:-4}" "${3:-4}" "$ST" "${4:-0}"
            sleep 5
        done
        ;;
    sweep_mb)
        for MB in "${MB_LIST[@]}"; do
            run_synthesis "${2:-4}" "$MB" "${3:-1}" "${4:-0}"
            sleep 5
        done
        ;;
    *)
        run_synthesis "$ARG" "${2:-4}" "${3:-1}" "${4:-0}"
        ;;
esac