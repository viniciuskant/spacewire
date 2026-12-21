#!/bin/bash
# Área das variantes do árbitro de saída, cada uma sozinha, para vários N (dc_shell em modo comum).
#   source setup.sh && bash tools/dc/run_dc_arb.sh
# ARB_MODS="sw_out_arb sw_out_arb_mask" escolhe as variantes; ARB_N="4 8" escolhe os N; DC_SHELL troca o executável.
# Tabela em tools/dc/runs/arb_<data>/tabela.txt (e tabela.csv); tools/dc/runs/arb_ultimo aponta para a última.

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

export ARB_MODS="${ARB_MODS:-sw_out_arb sw_out_arb_mask sw_out_arb_dbl sw_out_arb_rot sw_out_arb_sub}"
export ARB_N="${ARB_N:-4 8 16 32}"
export ARB_RUN_DIR="${DC_DIR}/runs/arb_$(date +%Y%m%d_%H%M%S)"
DC_SHELL="${DC_SHELL:-dc_shell}"

# o sw_out_arb entra sempre: a coluna "vs sw_out_arb" usa a área dele
case " ${ARB_MODS} " in
    *" sw_out_arb "*) ;;
    *) ARB_MODS="sw_out_arb ${ARB_MODS}" ;;
esac

for m in ${ARB_MODS}; do
    if [ ! -f "${RTL_DIR}/router/${m}.sv" ]; then
        echo "ERROR: ${RTL_DIR}/router/${m}.sv não existe" >&2
        exit 1
    fi
done

# pasta própria: não usa o .tmp nem o current_run_spw do fluxo do roteador
mkdir -p "$ARB_RUN_DIR/work" "$ARB_RUN_DIR/reports"
ln -sfn "$ARB_RUN_DIR" "${DC_DIR}/runs/arb_ultimo"
cd "$ARB_RUN_DIR/work" || exit 1

echo ">> Variantes: ${ARB_MODS}"
echo ">> N: ${ARB_N}"
echo ">> Pasta: ${ARB_RUN_DIR}"
"$DC_SHELL" -f "${DC_DIR}/scripts_arb/arb.tcl" < /dev/null 2>&1 | tee -i "$ARB_RUN_DIR/syn.log"

echo ""
if [ -f "$ARB_RUN_DIR/tabela.txt" ]; then
    cat "$ARB_RUN_DIR/tabela.txt"
    echo ">> Tabela: $ARB_RUN_DIR/tabela.txt (e tabela.csv)"
    if grep -q "falhou" "$ARB_RUN_DIR/tabela.txt"; then exit 1; fi
else
    echo "ERROR: tabela não gerada, veja $ARB_RUN_DIR/syn.log" >&2
    exit 1
fi
