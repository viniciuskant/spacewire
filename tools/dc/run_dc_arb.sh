#!/bin/bash
# Área do árbitro de saída: sw_out_arb x sw_out_arb_mask, cada um sozinho, para vários N.
#   source setup.sh && bash tools/dc/run_dc_arb.sh
# ARB_N="4 8" escolhe os N (padrão: 4 8 16 31 32). Tabela em tools/dc/runs/arb_<data>/tabela.txt

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

export ARB_N="${ARB_N:-4 8 16 31 32}"
export ARB_RUN_DIR="${DC_DIR}/runs/arb_$(date +%Y%m%d_%H%M%S)"

# pasta própria: não usa o .tmp nem o current_run_spw do fluxo do roteador
mkdir -p "$ARB_RUN_DIR/work" "$ARB_RUN_DIR/reports"
cd "$ARB_RUN_DIR/work" || exit 1

dc_shell -f "${DC_DIR}/scripts_arb/arb.tcl" < /dev/null 2>&1 | tee -i "$ARB_RUN_DIR/syn.log"

echo ""
if [ -f "$ARB_RUN_DIR/tabela.txt" ]; then
    cat "$ARB_RUN_DIR/tabela.txt"
    echo ">> Tabela: $ARB_RUN_DIR/tabela.txt (e tabela.csv)"
    if grep -q "falhou" "$ARB_RUN_DIR/tabela.txt"; then exit 1; fi
else
    echo "ERROR: tabela não gerada, veja $ARB_RUN_DIR/syn.log" >&2
    exit 1
fi
