#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RTL_DIR="${SCRIPT_DIR}/rtl"
TESTS_DIR="${SCRIPT_DIR}/tests"
BUILD_DIR="${SCRIPT_DIR}/build"
WAVES_DIR="${SCRIPT_DIR}/waves"
SRAM_DIR="${SCRIPT_DIR}/sg13g2_sram/verilog"
# modelos das células IHP instanciadas no RTL (rx_ds_fe), só para simulação
CELLS="${TESTS_DIR}/models/ihp_cells.sv"

VERILATOR_FLAGS="-Wall --assert --language 1800-2017 --timing \
--trace-structs --binary -Wno-fatal -j 0 \
--trace-fst --x-assign unique --x-initial unique"

mkdir -p "${BUILD_DIR}"
mkdir -p "${WAVES_DIR}"

if [ -z "${1:-}" ]; then
    echo "Digite o nome do teste:"
    read nome_do_teste
else
    nome_do_teste="$1"
fi

function cleanup {
    echo "Limpando arquivos temporarios..."
    rm -rf obj_dir
    rm -rf "${BUILD_DIR}"
    rm -rf "${WAVES_DIR}"
}

function run_sw_top_test {
    JOBS=$(nproc)
    echo "Executando teste sw_top"
    verilator --assert --top-module tb_sw_top --build --build-jobs "${JOBS}" \
        "${RTL_DIR}/spw_pkg.sv" \
        "${CELLS}" \
        "${TESTS_DIR}/top/tb_sw_top.sv" \
        "${RTL_DIR}/top/sw_top.sv" \
        "${RTL_DIR}/router/lookup_arb.sv" \
        "${RTL_DIR}/router/mem_router.sv" \
        "${SRAM_DIR}/RM_IHPSG13_2P_256x32_c2_bm_bist.v" \
        "${SRAM_DIR}/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v" \
        "${RTL_DIR}/router/sw_in_ctrl.sv" \
        "${RTL_DIR}/router/sw_crossbar.sv" \
        "${RTL_DIR}/router/sw_tc_unit.sv" \
        "${RTL_DIR}/router/sw_out_arb.sv" \
        "${RTL_DIR}/rmap/coded_port_zero.sv" \
        "${RTL_DIR}/codec/codec.sv" \
        "${RTL_DIR}/codec/credit.sv" \
        "${RTL_DIR}/codec/state_machine.sv" \
        "${RTL_DIR}/codec/rx/cdc_sys_rx.sv" \
        "${RTL_DIR}/codec/rx/rx_buffer_wr.sv" \
        "${RTL_DIR}/codec/rx/rx_decoder.sv" \
        "${RTL_DIR}/codec/rx/rx_ds_fe.sv" \
        "${RTL_DIR}/codec/rx/rx_link_mon.sv" \
        "${RTL_DIR}/codec/rx/rx.sv" \
        "${RTL_DIR}/codec/tx/cdc_sys_tx.sv" \
        "${RTL_DIR}/codec/tx/tx_ds_encoder.sv" \
        "${RTL_DIR}/codec/tx/tx_enable_gen.sv" \
        "${RTL_DIR}/codec/tx/tx_selector.sv" \
        "${RTL_DIR}/codec/tx/tx_serializer.sv" \
        "${RTL_DIR}/codec/tx/tx_spill.sv" \
        "${RTL_DIR}/codec/tx/tx.sv" \
        "${RTL_DIR}/codec/tx/tx_timecode_slot.sv" \
        "${RTL_DIR}/rmap/coded_port_zero.sv" \
        "${RTL_DIR}/rmap/rmap_crc8.sv" \
        "${RTL_DIR}/rmap/RMAP.sv" \
        "${RTL_DIR}/common/async_fifo.sv" \
        "${RTL_DIR}/common/fifo.sv" \
        "${RTL_DIR}/common/reset_sync.sv" \
        "${RTL_DIR}/common/sync_2ff.sv" \
        "${RTL_DIR}/common/sync_gray.sv" \
        ${VERILATOR_FLAGS}

    ./obj_dir/Vtb_sw_top
}


# Time-codes pelo sw_top: um nó externo em cada porta, casos TC1--TC11 (SEED=<n>, TC_ARGS=<plusargs>)
function run_sw_top_tc_test {
    JOBS=$(nproc)
    echo "Executando teste sw_top_tc"
    verilator --assert --top-module tb_sw_top_tc --build --build-jobs "${JOBS}" \
        -F "${RTL_DIR}/filelist.f" \
        "${CELLS}" \
        "${TESTS_DIR}/top/tb_sw_top_tc.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_sw_top_tc +verilator+error+limit+100 ${SEED:+"+verilator+seed+${SEED}"} ${TC_ARGS:-}
}

function run_sw_in_ctrl_test {
    echo "Executando teste sw_in_ctrl"
    verilator --top-module tb_sw_in_ctrl \
        "${RTL_DIR}/spw_pkg.sv" \
        "${TESTS_DIR}/router/tb_sw_in_ctrl.sv" \
        "${RTL_DIR}/router/sw_in_ctrl.sv" \
        "${RTL_DIR}/router/lookup_arb.sv" \
        "${RTL_DIR}/router/mem_router.sv" \
        "${SRAM_DIR}/RM_IHPSG13_2P_256x32_c2_bm_bist.v" \
        "${SRAM_DIR}/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v" \
        "${RTL_DIR}"/common/*.sv \
        +define+FUNCTIONAL -Wno-TIMESCALEMOD \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_sw_in_ctrl
}

function run_codec_link_test {
    echo "Executando teste codec_link"
    verilator --top-module tb_codec_link \
        "${RTL_DIR}/spw_pkg.sv" \
        "${CELLS}" \
        "${TESTS_DIR}/codec/tb_codec_link.sv" \
        "${RTL_DIR}"/common/*.sv \
        "${RTL_DIR}"/codec/*.sv \
        "${RTL_DIR}"/codec/rx/*.sv \
        "${RTL_DIR}"/codec/tx/*.sv \
        -Wno-TIMESCALEMOD \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_codec_link
}

function run_lookup_arb_test {
    echo "Executando teste lookup_arb"
    verilator --top-module tb_lookup_arb \
        "${TESTS_DIR}/router/tb_lookup_arb.sv" \
        "${RTL_DIR}/router/lookup_arb.sv" \
        "${RTL_DIR}/router/mem_router.sv" \
        "${SRAM_DIR}/RM_IHPSG13_2P_256x32_c2_bm_bist.v" \
        "${SRAM_DIR}/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v" \
        +define+FUNCTIONAL -Wno-TIMESCALEMOD \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_lookup_arb
}

# Registradores do roteador no mem_router (0x100--0x109): N=4 padrão e N=31 com identidade não padrão
function run_mem_router_test {
    echo "Executando teste mem_router"
    verilator --top-module tb_mem_router \
        "${TESTS_DIR}/router/tb_mem_router.sv" \
        "${RTL_DIR}/router/mem_router.sv" \
        "${SRAM_DIR}/RM_IHPSG13_2P_256x32_c2_bm_bist.v" \
        "${SRAM_DIR}/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v" \
        +define+FUNCTIONAL -Wno-TIMESCALEMOD \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_mem_router
}

function run_sw_out_arb_test {
    echo "Executando teste sw_out_arb"
    verilator --top-module tb_sw_out_arb \
        "${TESTS_DIR}/router/tb_sw_out_arb.sv" \
        "${RTL_DIR}/router/sw_out_arb.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_sw_out_arb
}

# Equivalência ciclo a ciclo sw_out_arb x sw_out_arb_mask, N = 2 a 32 (SEED=<n>); fora do grupo router
function run_sw_out_arb_eq_test {
    echo "Executando teste sw_out_arb_eq"
    verilator --top-module tb_sw_out_arb_eq \
        "${TESTS_DIR}/router/tb_sw_out_arb_eq.sv" \
        "${RTL_DIR}/router/sw_out_arb.sv" \
        "${RTL_DIR}/router/sw_out_arb_mask.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_sw_out_arb_eq +verilator+error+limit+100 ${SEED:+"+verilator+seed+${SEED}"}
}

function run_sw_tc_unit_test {
    echo "Executando teste sw_tc_unit"
    verilator --top-module tb_sw_tc_unit \
        "${TESTS_DIR}/router/tb_sw_tc_unit.sv" \
        "${RTL_DIR}/router/sw_tc_unit.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_sw_tc_unit
}

function run_spw_switch_test {
    echo "Executando teste spw_switch"
    verilator --top-module tb_spw_switch \
        "${RTL_DIR}/spw_pkg.sv" \
        "${TESTS_DIR}/router/tb_spw_switch.sv" \
        "${RTL_DIR}"/router/*.sv \
        "${RTL_DIR}"/common/*.sv \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_spw_switch
}

function run_rmap_crc8_test {
    echo "Executando teste rmap_crc8"
    verilator --top-module tb_rmap_crc8 \
        "${TESTS_DIR}/rmap/tb_rmap_crc8.sv" \
        "${RTL_DIR}/rmap/rmap_crc8.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_rmap_crc8
}

function run_RMAP_test {
    echo "Executando teste RMAP"
    verilator --top-module tb_RMAP \
        "${RTL_DIR}/spw_pkg.sv" \
        "${TESTS_DIR}/rmap/tb_RMAP.sv" \
        "${RTL_DIR}/rmap/RMAP.sv" \
        "${RTL_DIR}/rmap/rmap_crc8.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_RMAP
}

function run_coded_port_zero_test {
    echo "Executando teste Port Zero"
    verilator --top-module tb_coded_port_zero \
        "${RTL_DIR}/spw_pkg.sv" \
        "${TESTS_DIR}/rmap/tb_coded_port_zero.sv" \
        "${RTL_DIR}/rmap/coded_port_zero.sv" \
        "${RTL_DIR}"/common/*.sv \
        "${RTL_DIR}/rmap/RMAP.sv" \
        "${RTL_DIR}/rmap/rmap_crc8.sv" \
        ${VERILATOR_FLAGS}
    ./obj_dir/Vtb_coded_port_zero
}

ROUTER_TESTS="lookup_arb mem_router sw_in_ctrl sw_out_arb sw_tc_unit sw_top sw_top_tc rmap_crc8 RMAP coded_port_zero"
CODEC_TESTS="codec_link"
ALL_TESTS="${CODEC_TESTS} ${ROUTER_TESTS}"

# Roda cada teste da lista em outro processo (bash "$0" <teste>), com log em logs/<teste>.log.
# PASS = codigo de saida 0 e nenhum "%Error" no log. Um FAIL nao interrompe os demais.
function run_suite {
    local logs_dir="${SCRIPT_DIR}/logs"
    local teste log rc resumo
    local total=0 passou=0
    local resultados=()

    mkdir -p "${logs_dir}"

    for teste in "$@"; do
        log="${logs_dir}/${teste}.log"
        total=$((total + 1))
        echo "==> ${teste}"

        rc=0
        bash "$0" "${teste}" > "${log}" 2>&1 || rc=$?

        if [ "${rc}" -eq 0 ] && ! grep -q "%Error" "${log}"; then
            passou=$((passou + 1))
            resultados+=("PASS  ${teste}")
            resumo="$(grep "RESUMO" "${log}" | tail -n 1 || true)"
            if [ -n "${resumo}" ]; then
                echo "    PASS  ${resumo}"
            else
                echo "    PASS"
            fi
        else
            resultados+=("FAIL  ${teste}")
            echo "    FAIL  (codigo ${rc}, ver ${log})"
        fi
    done

    echo ""
    echo "================ RESULTADO ================"
    printf '%s\n' "${resultados[@]}"
    echo "==========================================="
    echo "${passou} de ${total} passaram"
    echo "Logs em: ${logs_dir}/"

    if [ "${passou}" -ne "${total}" ]; then
        exit 1
    fi
    exit 0
}


case "${nome_do_teste}" in
    codec_link)
        run_codec_link_test
        ;;
    lookup_arb)
        run_lookup_arb_test
        ;;
    mem_router)
        run_mem_router_test
        ;;
    sw_in_ctrl)
        run_sw_in_ctrl_test
        ;;
    sw_out_arb)
        run_sw_out_arb_test
        ;;
    sw_out_arb_eq)
        run_sw_out_arb_eq_test
        ;;
    sw_tc_unit)
        run_sw_tc_unit_test
        ;;
    sw_top)
        run_sw_top_test
        ;;
    sw_top_tc)
        run_sw_top_tc_test
        ;;
    rmap_crc8)
        run_rmap_crc8_test
        ;;
    RMAP)
        run_RMAP_test
        ;;
    coded_port_zero)
        run_coded_port_zero_test
        ;;
    router)
        run_suite ${ROUTER_TESTS}
        ;;
    all)
        run_suite ${ALL_TESTS}
        ;;
    clean)
        cleanup
        ;;
    help)
        echo "Uso: ./run_tests.sh <teste>"
        echo ""
        echo "Testes individuais:"
        echo "  ${ALL_TESTS}"
        echo ""
        echo "Grupos (rodam varios testes, logs em logs/<teste>.log e resumo no final;"
        echo "saem com codigo 1 se algum teste falhar):"
        echo "  router  -> ${ROUTER_TESTS}"
        echo "  all     -> todos os testes acima"
        echo ""
        echo "Outros:"
        echo "  clean   -> apaga obj_dir, build e waves"
        echo ""
        echo "Exemplos:"
        echo "  ./run_tests.sh sw_in_ctrl"
        echo "  ./run_tests.sh router"
        ;;
    *)
        echo "Teste desconhecido: ${nome_do_teste}"
        exit 1
        ;;
esac

exit 0