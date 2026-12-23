#!/bin/bash
# Síntese topográfica do roteador inteiro (mesmo fluxo do run_dc_spw.sh) para cada árbitro de saída e cada N.
# ARB_MODS="sw_out_arb sw_out_arb_mask" escolhe os árbitros; SPW_N="31 16 8 4" escolhe os N.

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi

ARB_MODS="${ARB_MODS:-sw_out_arb sw_out_arb_mask}"
SPW_N="${SPW_N:-31 16 8 4}"
REF=sw_out_arb

# Bibliotecas físicas do modo topográfico (tools/lc/run_build_ihp_libs.sh)
PDK_LIB="${PROJECT_ROOT}/common/pdk/ihp130"
for f in "${PDK_LIB}/ihp_sg13g2_tech.tf" "${PDK_LIB}/ihp_sg13g2_ndm" "${PDK_LIB}/ihp_sg13g2_sram_ndm" \
         "${PDK_LIB}/sg13g2_sram/db/RM_IHPSG13_2P_256x32_c2_bm_bist_slow_1p08V_125C.db"; do
    if [ ! -e "$f" ]; then
        echo "ERROR: falta $f. Rode 'bash tools/lc/run_build_ihp_libs.sh' antes." >&2
        exit 1
    fi
done

BASE="${DC_DIR}/runs/spw_arb_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BASE"
ln -sfn "$BASE" "${DC_DIR}/runs/spw_arb_ultimo"
export RESULTS="$BASE/resultados.csv"
echo "N,arbitro,n_arb,area_chip_um2,area_arb_um2,pct_arb,area_xbar_um2,slack_chip_ns,slack_arb_ns" > "$RESULTS"
echo ">> Árbitros: ${ARB_MODS}"
echo ">> N: ${SPW_N}"
echo ">> Pasta: ${BASE}"

for n in ${SPW_N}; do
    for arb in ${ARB_MODS}; do
        echo ">> ${arb} N=${n} (início $(date +%H:%M))"
        W="$BASE/${arb}_N${n}"
        # Cópias do RTL (árbitro trocado no sw_top) e dos scripts (N trocado); o repositório não muda
        mkdir -p "$W/dc/.tmp"
        cp -r "$RTL_DIR" "$W/rtl"
        cp -r "$DC_DIR/scripts_spw" "$W/dc/scripts_spw"
        sed -i "s/^\(\s*\)sw_out_arb #(/\1${arb} #(/" "$W/rtl/top/sw_top.sv"
        sed -i "s/^set N_PORTS .*/set N_PORTS ${n}/" "$W/dc/scripts_spw/dc_setup.tcl"
        if ! grep -q "^\s*${arb} #(" "$W/rtl/top/sw_top.sv" || ! grep -q "^set N_PORTS ${n}$" "$W/dc/scripts_spw/dc_setup.tcl"; then
            echo "ERROR: não consegui trocar o árbitro ou o N em $W" >&2
            exit 1
        fi

        ( cd "$W/dc/.tmp" && RTL_DIR="$W/rtl" DC_DIR="$W/dc" ARB_NAME="$arb" \
              dcnxt_shell -topo -f "${PROJECT_ROOT}/tools/dc/scripts_arb/spw_arb.tcl" < /dev/null > syn.log 2>&1 )
        if ! grep -q "^${n},${arb}," "$RESULTS"; then
            echo "${n},${arb},falhou,,,,,," >> "$RESULTS"
            echo "   falhou: veja $W/dc/.tmp/syn.log"
        else
            echo "   ok (fim $(date +%H:%M))"
        fi
    done
done

# Tabela; "vs" = área dos árbitros / área dos árbitros do sw_out_arb no mesmo N
awk -F, -v ref="$REF" '
    NR == 1 { next }
    { row[NR] = $0; if ($2 == ref && $3 != "falhou") base[$1] = $5 }
    END {
        printf "%4s | %-16s | %5s | %12s | %12s | %6s | %11s | %10s | %9s | %5s\n", "N", "arbitro", "arbs", "chip um2", "arbs um2", "% chip", "xbar um2", "slack chip", "slack arb", "vs"
        for (i = 2; i <= NR; i++) {
            split(row[i], c, ",")
            if (c[3] == "falhou") { printf "%4s | %-16s | falhou\n", c[1], c[2]; continue }
            vs = (c[1] in base) ? sprintf("%.2f", c[5] / base[c[1]]) : "-"
            printf "%4s | %-16s | %5s | %12.1f | %12.1f | %5.1f%% | %11.1f | %10.2f | %9.2f | %5s\n", c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], vs
        }
    }' "$RESULTS" | tee "$BASE/tabela.txt"
echo ">> Tabela: $BASE/tabela.txt (e resultados.csv)"
