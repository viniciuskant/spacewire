#!/bin/bash
# sim/router no vcs (tools/vcs/Makefile) com o sw_out_arb e com o sw_out_arb_mask, cada um numa cópia do repositório.
# NS="4 8 31" escolhe os N; SEEDS="1 2 3" as sementes; TESTS="router_path_test ..." os testes; ARB_MODS os árbitros;
# COV=1 liga a cobertura de código do Makefile. Saída em ~/vcs_arb/<data> (~/vcs_arb/ultimo); o repositório não muda.

if [ -z "${PROJECT_ROOT:-}" ]; then
    echo "ERROR: Variáveis de ambiente não encontradas. Rode 'source setup.sh' na raiz do projeto primeiro!" >&2
    exit 1
fi
if ! command -v vcs > /dev/null; then
    echo "ERROR: vcs não encontrado (module avail vcs)." >&2
    exit 1
fi

ARB_MODS="${ARB_MODS:-sw_out_arb sw_out_arb_mask}"
NS="${NS:-4}"
SEEDS="${SEEDS:-1 2 3}"
TESTS="${TESTS:-router_link_up_test router_reg_reset_test router_reg_access_test router_path_test router_logical_test router_discard_test router_tc_test router_link_drop_test router_port_error_test router_run_div_test router_hotspot_test router_random_test}"
COV="${COV:-0}"
REF=sw_out_arb

BASE="${VCS_ARB_DIR:-$HOME/vcs_arb}/$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BASE"
ln -sfn "$BASE" "$(dirname "$BASE")/ultimo"
echo ">> Árbitros: ${ARB_MODS} | N: ${NS} | sementes: ${SEEDS}"
echo ">> Pasta: ${BASE}"

# Cópia só do que o Makefile usa: o sim/router lê o rtl/ pelo sim/router.f -> rtl/filelist.f (caminhos relativos)
for arb in ${ARB_MODS}; do
    C="$BASE/$arb/repo"
    mkdir -p "$C/common/pdk/ihp130/sg13g2_sram" "$C/docs/internal" "$C/tools" "$BASE/$arb/logs"
    cp -r "$PROJECT_ROOT/rtl" "$PROJECT_ROOT/sim" "$C/"
    cp -r "$PROJECT_ROOT/common/pdk/ihp130/sg13g2_sram/verilog" "$C/common/pdk/ihp130/sg13g2_sram/"
    cp "$PROJECT_ROOT/docs/internal/spec.adoc" "$C/docs/internal/"
    mkdir -p "$C/tools/vcs"
    cp "$PROJECT_ROOT/tools/vcs/Makefile" "$PROJECT_ROOT/tools/vcs/req_table.py" "$C/tools/vcs/"
    if [ "$arb" != "$REF" ]; then
        # troca a instância u_arb e põe o arquivo do árbitro na lista, logo depois do sw_out_arb.sv
        sed -i "s/^\(\s*\)sw_out_arb #(/\1${arb} #(/" "$C/rtl/top/sw_top.sv"
        sed -i "s#^router/sw_out_arb.sv\s*\$#router/sw_out_arb.sv\nrouter/${arb}.sv#" "$C/rtl/filelist.f"
    fi
    # confere a troca: 1 linha no sw_top (0 no original) e o árbitro na lista de arquivos
    n_top=$(diff "$PROJECT_ROOT/rtl/top/sw_top.sv" "$C/rtl/top/sw_top.sv" | grep -c '^>')
    want=$([ "$arb" = "$REF" ] && echo 0 || echo 1)
    if [ "$n_top" -ne "$want" ] || ! grep -q "^\s*${arb} #(" "$C/rtl/top/sw_top.sv" || ! grep -q "^router/${arb}.sv" "$C/rtl/filelist.f"; then
        echo "ERROR: troca do árbitro errada em $C ($n_top linhas mudaram no sw_top.sv)" >&2
        exit 1
    fi
    echo ">> $arb: $n_top linha(s) trocada(s) no sw_top.sv"
done

# Build por N e por árbitro; cada rodada vira logs/router_n<N>_<teste>_s<semente>_run.log (formato do req_table.py)
for n in ${NS}; do
    for arb in ${ARB_MODS}; do
        V="$BASE/$arb/repo/tools/vcs"; L="$BASE/$arb/logs"
        echo ">> $arb N=$n: build (início $(date +%H:%M))"
        if ! ( cd "$V" && make --no-print-directory router_build N_PORTS="$n" COV="$COV" ) > "$L/build_n$n.log" 2>&1; then
            echo "   build falhou: veja $L/build_n$n.log"
            continue
        fi
        for t in ${TESTS}; do
            for s in ${SEEDS}; do
                ( cd "$V" && make --no-print-directory router_run N_PORTS="$n" TEST="$t" SEED="$s" COV="$COV" ) > /dev/null 2>&1
                mv "$V/work/router_n${n}_${t}_run.log" "$L/router_n${n}_${t}_s${s}_run.log" 2> /dev/null
            done
        done
        echo "   fim $(date +%H:%M)"
    done
done

# Linha de log sem caminho da cópia, data, versão e tempo de CPU (o resto, inclusive os instantes, tem que bater)
normaliza() {
    sed -E -e "s#${BASE}/[^/ ]+/#<copia>/#g" \
        -e '/Chronologic VCS|Compiler version|Runtime version|CPU Time|Data structure size|Contains Synopsys proprietary|^Command:/d' \
        -e '/^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) [A-Z][a-z]{2} +[0-9]+ [0-9:]{8} [0-9]{4}$/d' "$1"
}
resultado() {
    if [ ! -f "$1" ]; then echo "sem log"
    elif grep -q '\*\*\* TEST PASSED \*\*\*' "$1"; then echo "PASS"
    elif grep -q '\*\*\* TEST FAILED \*\*\*' "$1"; then echo "FAIL"
    else echo "sem fim"; fi
}

# Tabela de requisitos de cada árbitro
for arb in ${ARB_MODS}; do
    C="$BASE/$arb/repo"
    ls "$BASE/$arb/logs/"router_n*_run.log > /dev/null 2>&1 && \
        python3 "$C/tools/vcs/req_table.py" --spec "$C/docs/internal/spec.adoc" "$BASE/$arb/logs/"router_n*_run.log > "$BASE/$arb/req_table.txt" 2>&1
done

# Tabela PASS/FAIL e diff dos logs de cada árbitro contra o sw_out_arb
# sem pipe no bloco: as contagens têm que sobrar para o código de saída
iguais=0; difs=0
{
    printf "%4s | %-26s | %3s | %-8s" "N" "teste" "sem" "$REF"
    for arb in ${ARB_MODS}; do [ "$arb" != "$REF" ] && printf " | %-16s | %-6s" "$arb" "log"; done
    printf "\n"
    for n in ${NS}; do for t in ${TESTS}; do for s in ${SEEDS}; do
        f="router_n${n}_${t}_s${s}_run.log"; r="$BASE/$REF/logs/$f"
        printf "%4s | %-26s | %3s | %-8s" "$n" "$t" "s$s" "$(resultado "$r")"
        for arb in ${ARB_MODS}; do
            [ "$arb" = "$REF" ] && continue
            a="$BASE/$arb/logs/$f"
            if [ -f "$r" ] && [ -f "$a" ] && diff -q <(normaliza "$r") <(normaliza "$a") > /dev/null; then
                d="igual"; iguais=$((iguais + 1))
            else
                d="DIFERE"; difs=$((difs + 1))
                { echo "== $f ($REF x $arb)"; diff <(normaliza "$r" 2> /dev/null) <(normaliza "$a" 2> /dev/null) | head -6; } >> "$BASE/diff_logs.txt"
            fi
            printf " | %-16s | %-6s" "$(resultado "$a")" "$d"
        done
        printf "\n"
    done; done; done
    echo "Logs iguais: $iguais | diferentes: $difs (primeiras linhas de cada diferença em diff_logs.txt)"
    for arb in ${ARB_MODS}; do
        [ "$arb" = "$REF" ] && continue
        if [ -f "$BASE/$REF/req_table.txt" ] && [ -f "$BASE/$arb/req_table.txt" ] && \
       diff -q <(sed -E "s#${BASE}/[^/ ]+/#<copia>/#g" "$BASE/$REF/req_table.txt") \
               <(sed -E "s#${BASE}/[^/ ]+/#<copia>/#g" "$BASE/$arb/req_table.txt") > /dev/null; then
            echo "Tabela de requisitos: $arb igual ao $REF"
        else
            echo "Tabela de requisitos: $arb DIFERE do $REF (veja $BASE/*/req_table.txt)"
        fi
    done
} > "$BASE/tabela.txt"
cat "$BASE/tabela.txt"
echo ">> Tabela: $BASE/tabela.txt"
[ "$difs" -eq 0 ]
