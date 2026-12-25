import sys
import os
import re
from collections import defaultdict

import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.patches as patches
import squarify

from dotenv import load_dotenv

load_dotenv()

CODE_REPORT = f"{os.getenv('DC_DIR')}/current_run_codec/reports/3_inc_compile_power_full.rpt"

OUTPUT_DIR = "./results/power/codec"
THRESHOLD_PCT = 0.1

PLOT_DPI = 150
FIG_W = 14.0
FIG_H = 14.0

OUTPUT_CSV = "codec_power_summary.csv"
OUTPUT_PNG = "codec_power.png"

# Âncora '$' no final garante que apenas os blocos pai sejam somados (evita dupla contagem dos filhos)
PATTERNS = [
    (re.compile(r"^(u_rx_buf)$"), "FIFO RX"),
    (re.compile(r"^(u_tx_buf)$"), "FIFO TX"),
    (re.compile(r"^(u_credit)$"), "Credit Bank"),
    (re.compile(r"^(u_fsm)$"),    "FSM"),
    (re.compile(r"^(u_rx)$"),     "RX"),
    (re.compile(r"^(u_tx)$"),     "TX"),
    (re.compile(r"^\s*(CLOCK_TREE_EST)\b"), "Clock Tree (CTS est.)")
]

# Aceita 'codec' ou 'codec_...' (caso o DC tenha parametrizado o nome do top, ex: codec_RX_AW6_TX_AW6)
TOP_PATTERN = re.compile(r"^codec(?:_\S+)?$")

PALETTE = [
    "#9ecae1", "#a1d99b", "#fdd0a2", "#bcbddc", "#fc9272",
    "#c7e9c0", "#fee0d2", "#deebf7", "#e5f5e0", "#fde0dd",
]
OTHERS_COLOR = "#d9d9d9"


def parse_power_report(filepath):
    """Lê o report_power -hierarchy tratando quebras de linha e módulos entre parênteses."""
    powers = {}
    top_children = {}
    unit = "mW"

    nums_pattern = (
        r"(?:[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?\s+)+"
        r"(?P<tot>[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)\s+"
        r"(?P<pct>[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)\s*$"
    )

    full_line_re = re.compile(r"^(?P<indent>\s*)(?P<inst>\S+)(?:\s+\([^)]+\))?\s+" + nums_pattern)
    name_only_re = re.compile(r"^(?P<indent>\s*)(?P<inst>\S+)(?:\s+\([^)]+\))?\s*$")
    nums_only_re = re.compile(r"^\s+" + nums_pattern)

    pending_inst = None
    pending_indent = 0

    with open(filepath, "r", errors="ignore") as f:
        for line in f:
            if "Dynamic Power Units" in line:
                m_unit = re.search(r"=\s*\d*\s*([a-zA-Z]+)", line)
                if m_unit:
                    unit = m_unit.group(1)
                continue

            stripped = line.strip()
            if not stripped or stripped.startswith("---") or stripped.startswith("Hierarchy") or stripped.startswith("Switch"):
                pending_inst = None
                continue

            if pending_inst is not None:
                m_nums = nums_only_re.match(line)
                if m_nums:
                    val = float(m_nums.group("tot"))
                    powers[pending_inst] = val
                    if pending_indent == 2:
                        top_children[pending_inst] = val
                    pending_inst = None
                    continue
                else:
                    pending_inst = None

            m_full = full_line_re.match(line)
            if m_full:
                inst = m_full.group("inst")
                indent = len(m_full.group("indent"))
                val = float(m_full.group("tot"))
                powers[inst] = val
                if indent == 2:
                    top_children[inst] = val
                continue

            m_name = name_only_re.match(line)
            if m_name:
                pending_inst = m_name.group("inst")
                pending_indent = len(m_name.group("indent"))

    return powers, top_children, unit


def parse_and_group(filepath):
    raw, top_children, unit = parse_power_report(filepath)
    grouped = defaultdict(float)
    matched_raw_names = set()
    total = 0.0
    total_found = False

    for name, pwr in raw.items():
        if TOP_PATTERN.fullmatch(name):
            total = pwr
            total_found = True
            continue
        for pattern, label in PATTERNS:
            if pattern.match(name):
                grouped[label] = pwr
                matched_raw_names.add(name)
                break

    if not total_found:
        print(f"[warn] sem 'codec' em {filepath}")

    unmapped_others = {
        name: pwr for name, pwr in top_children.items()
        if name not in matched_raw_names
    }

    result = {"TOTAL": total, "_UNMAPPED_OTHERS_": unmapped_others}
    result.update(grouped)
    return result, unit


def print_summary(data, unit):
    total = data.get("TOTAL", 0.0)
    unmapped = data.get("_UNMAPPED_OTHERS_", {})

    print(f"\n=== Potência por bloco ({unit}) ===\n")
    print(f"{'Module':<20} {f'Power ({unit})':>16} {'%':>8}")

    numeric_items = [
        (k, v) for k, v in data.items()
        if k != "_UNMAPPED_OTHERS_" and isinstance(v, (int, float))
    ]

    for name, pwr in sorted(numeric_items, key=lambda x: -x[1]):
        pct = 100.0 * pwr / total if total > 0 else 0.0
        print(f"{name:<20} {pwr:>16.4f} {pct:>7.1f}%")

    print(f"\n=== Detalhamento dos Módulos em 'Others' ({unit}) ===")
    if unmapped:
        for name, pwr in sorted(unmapped.items(), key=lambda x: -x[1]):
            pct = (100.0 * pwr / total) if total > 0 else 0.0
            print(f"  - [Não mapeado em PATTERNS] {name:<30} : {pwr:.4f} {unit} ({pct:.2f}%)")
    else:
        print("  - Todos os blocos de primeiro nível estão mapeados em PATTERNS.")

    for name, pwr in sorted(numeric_items, key=lambda x: -x[1]):
        if name == "TOTAL":
            continue
        pct = (100.0 * pwr / total) if total > 0 else 0.0
        if 0 < pct < THRESHOLD_PCT:
            print(f"  - [Abaixo de {THRESHOLD_PCT}%]         {name:<30} : {pwr:.4f} {unit} ({pct:.2f}%)")


def save_csv(base, data):
    os.makedirs(base, exist_ok=True)
    total = data.get("TOTAL", 0.0)
    rows = [
        {
            "Module": name,
            "Power": pwr,
            "Pct": 100.0 * pwr / total if total > 0 else 0.0,
        }
        for name, pwr in sorted(
            ((k, v) for k, v in data.items() if k != "_UNMAPPED_OTHERS_" and isinstance(v, (int, float))),
            key=lambda x: -x[1]
        )
    ]
    out = os.path.join(base, OUTPUT_CSV)
    pd.DataFrame(rows).to_csv(out, index=False)
    print(f"\n[ok] CSV: {out}")


# Treemap
def _font_size(dx, dy):
    a = dx * dy
    return 4.5 if a < 15 else 7.5 if a < 40 else 9 if a < 100 else 11.0 if a < 250 else 14.0 if a < 600 else 18.0


def _fmt_power(p, unit):
    if p >= 100:  return f"{p:,.1f} {unit}"
    if p >= 10:   return f"{p:.2f} {unit}"
    if p >= 1:    return f"{p:.3f} {unit}"
    return f"{p:.4f} {unit}"


def _draw_treemap(ax, data, total, unit):
    items = [
        (name, pwr)
        for name, pwr in data.items()
        if name not in ("TOTAL", "_UNMAPPED_OTHERS_") and isinstance(pwr, (int, float))
        and total > 0 and 100.0 * pwr / total >= THRESHOLD_PCT
    ]
    items.sort(key=lambda x: -x[1])

    others = total - sum(p for _, p in items)
    if others > 1e-9:
        items.append(("Others", others))

    names = [n for n, _ in items]
    powers = [p for _, p in items]
    pcts = [100.0 * p / total if total > 0 else 0.0 for p in powers]

    rects = squarify.squarify(
        squarify.normalize_sizes(powers, 100.0, 100.0),
        0.0, 0.0, 100.0, 100.0,
    )

    flipped = [
        {"x": r["x"], "y": 100.0 - r["y"] - r["dy"], "dx": r["dx"], "dy": r["dy"]}
        for r in rects
    ]

    for i, (r, name, pwr, pct) in enumerate(zip(flipped, names, powers, pcts)):
        color = OTHERS_COLOR if name == "Others" else PALETTE[i % len(PALETTE)]
        ax.add_patch(patches.Rectangle(
            (r["x"], r["y"]), r["dx"], r["dy"],
            facecolor=color, edgecolor="white", linewidth=2.5, zorder=2,
        ))
        ax.text(
            r["x"] + r["dx"] / 2, r["y"] + r["dy"] / 2,
            f"{name}\n{_fmt_power(pwr, unit)}\n({pct:.1f}%)",
            ha="center", va="center",
            fontsize=_font_size(r["dx"], r["dy"]),
            zorder=3, clip_on=True,
        )

    ax.set_xlim(0, 100)
    ax.set_ylim(0, 100)
    ax.set_aspect("equal")
    ax.axis("off")
    ax.set_title(
        f"Codec   |   Total = {_fmt_power(total, unit)}   |   {len(names)} blocos",
        fontsize=30, pad=10,
    )


def plot(base, data, unit):
    os.makedirs(base, exist_ok=True)
    total = data.get("TOTAL", 0.0)
    if total <= 0:
        total = sum(
            p for k, p in data.items()
            if k not in ("TOTAL", "_UNMAPPED_OTHERS_") and isinstance(p, (int, float))
        )
        print(f"[warn] TOTAL inválido, usando soma = {total:.4f}")

    fig, ax = plt.subplots(figsize=(FIG_W, FIG_H))
    _draw_treemap(ax, data, total, unit)
    plt.tight_layout()

    out = os.path.join(base, OUTPUT_PNG)
    plt.savefig(out, dpi=PLOT_DPI, bbox_inches="tight")
    plt.close(fig)
    print(f"[ok] Figura: {out}")


def main():
    report = sys.argv[1] if len(sys.argv) > 1 else CODE_REPORT
    if not report:
        raise SystemExit(
            "Uso: python plot_power_codec.py <caminho_do_relatorio>\n"
            "  ou defina DC_DIR no .env"
        )
    if not os.path.isfile(report):
        raise SystemExit(f"Relatório não encontrado: {report}")

    print(f"[i] Relatório: {report}")
    data, unit = parse_and_group(report)
    print_summary(data, unit)
    save_csv(OUTPUT_DIR, data)
    plot(OUTPUT_DIR, data, unit)


if __name__ == "__main__":
    main()
