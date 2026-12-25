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

CODE_REPORT = f"{os.getenv('DC_DIR')}/current_run_codec/reports/3_inc_compile_area_hierarchy.rpt"

OUTPUT_DIR = "./results/area/codec"
THRESHOLD_PCT = 0.1

PLOT_DPI = 150
FIG_W = 14.0
FIG_H = 14.0

OUTPUT_CSV = "codec_area_summary_codec.csv"
OUTPUT_PNG = "codec_area.png"

PATTERNS = [
    (re.compile(r"^(u_rx_buf)(?:[/\.]|$)"), "FIFO RX"),
    (re.compile(r"^(u_tx_buf)(?:[/\.]|$)"), "FIFO TX"),
    (re.compile(r"^(u_credit)(?:[/\.]|$)"), "Credit Bank"),
    (re.compile(r"^(u_fsm)(?:[/\.]|$)"),    "FSM"),
    (re.compile(r"^(u_rx)(?:[/\.]|$)"),     "RX"),
    (re.compile(r"^(u_tx)(?:[/\.]|$)"),     "TX"),
]

TOP_PATTERN = re.compile(r"^codec$")

PALETTE = [
    "#9ecae1", "#a1d99b", "#fdd0a2", "#bcbddc", "#fc9272",
    "#c7e9c0", "#fee0d2", "#deebf7", "#e5f5e0", "#fde0dd",
]
OTHERS_COLOR = "#d9d9d9"

def parse_report(filepath):
    """Lê 'nome area pct ...' de cada linha."""
    areas = {}
    with open(filepath, "r", errors="ignore") as f:
        for line in f:
            parts = line.split()
            if len(parts) < 2:
                continue
            try:
                areas[parts[0]] = float(parts[1].replace(",", ""))
            except ValueError:
                continue
    return areas


def parse_and_group(filepath):
    raw = parse_report(filepath)
    grouped = defaultdict(float)
    total = 0.0
    total_found = False

    for name, area in raw.items():
        if TOP_PATTERN.fullmatch(name):
            total = area
            total_found = True
            continue
        for pattern, label in PATTERNS:
            if pattern.match(name):
                grouped[label] += area
                break

    if not total_found:
        print(f"[warn] sem 'codec' em {filepath}")

    result = {"TOTAL": total}
    result.update(grouped)
    return result

def print_summary(data):
    total = data.get("TOTAL", 0.0)
    print("\n=== Área por bloco (µm²) ===\n")
    print(f"{'Module':<20} {'Area (µm²)':>14} {'%':>8}")
    for name, area in sorted(data.items(), key=lambda x: -x[1]):
        pct = 100.0 * area / total if total > 0 else 0.0
        print(f"{name:<20} {area:>14.2f} {pct:>7.1f}%")


def save_csv(base, data):
    os.makedirs(base, exist_ok=True)
    total = data.get("TOTAL", 0.0)
    rows = [
        {
            "Module": name,
            "Area": area,
            "Pct": 100.0 * area / total if total > 0 else 0.0,
        }
        for name, area in sorted(data.items(), key=lambda x: -x[1])
    ]
    out = os.path.join(base, OUTPUT_CSV)
    pd.DataFrame(rows).to_csv(out, index=False)
    print(f"[ok] CSV: {out}")


# Treemap
def _font_size(dx, dy):
    a = dx * dy
    return 4.5 if a < 15 else 7.5 if a < 40 else 9 if a < 100 else 11.0 if a < 250 else 14.0 if a < 600 else 18.0


def _fmt_area(a):
    if a >= 1000: return f"{a:,.0f} µm²"
    if a >= 10:   return f"{a:.0f} µm²"
    if a >= 1:    return f"{a:.1f} µm²"
    return f"{a:.2f} µm²"


def _draw_treemap(ax, data, total):
    items = [
        (name, area)
        for name, area in data.items()
        if name != "TOTAL" and total > 0 and 100.0 * area / total >= THRESHOLD_PCT
    ]
    items.sort(key=lambda x: -x[1])

    others = total - sum(a for _, a in items)
    if others > 1e-9:
        items.append(("Others", others))

    names = [n for n, _ in items]
    areas = [a for _, a in items]
    pcts = [100.0 * a / total if total > 0 else 0.0 for a in areas]

    rects = squarify.squarify(
        squarify.normalize_sizes(areas, 100.0, 100.0),
        0.0, 0.0, 100.0, 100.0,
    )

    flipped = [
        {"x": r["x"], "y": 100.0 - r["y"] - r["dy"], "dx": r["dx"], "dy": r["dy"]}
        for r in rects
    ]

    for i, (r, name, area, pct) in enumerate(zip(flipped, names, areas, pcts)):
        color = OTHERS_COLOR if name == "Others" else PALETTE[i % len(PALETTE)]
        ax.add_patch(patches.Rectangle(
            (r["x"], r["y"]), r["dx"], r["dy"],
            facecolor=color, edgecolor="white", linewidth=2.5, zorder=2,
        ))
        ax.text(
            r["x"] + r["dx"] / 2, r["y"] + r["dy"] / 2,
            f"{name}\n{_fmt_area(area)}\n({pct:.1f}%)",
            ha="center", va="center",
            fontsize=_font_size(r["dx"], r["dy"]),
            zorder=3, clip_on=True,
        )

    ax.set_xlim(0, 100); ax.set_ylim(0, 100)
    ax.set_aspect("equal"); ax.axis("off")
    ax.set_title(
        f"Codec   |   Total = {total:,.0f} µm²   |   {len(names)} blocos",
        fontsize=30, pad=10,
    )


def plot(base, data):
    os.makedirs(base, exist_ok=True)
    total = data.get("TOTAL", 0.0)
    if total <= 0:
        total = sum(a for k, a in data.items() if k != "TOTAL")
        print(f"[warn] TOTAL inválido, usando soma = {total:.2f}")

    fig, ax = plt.subplots(figsize=(FIG_W, FIG_H))
    _draw_treemap(ax, data, total)
    plt.tight_layout()

    out = os.path.join(base, OUTPUT_PNG)
    plt.savefig(out, dpi=PLOT_DPI, bbox_inches="tight")
    plt.close(fig)
    print(f"[ok] Figura: {out}")


def main():
    report = sys.argv[1] if len(sys.argv) > 1 else CODE_REPORT
    if not report:
        raise SystemExit(
            "Uso: python plot_area.py <caminho_do_relatorio>\n"
            "  ou defina CODE_REPORT no .env"
        )
    if not os.path.isfile(report):
        raise SystemExit(f"Relatório não encontrado: {report}")

    print(f"[i] Relatório: {report}")
    data = parse_and_group(report)
    print_summary(data)
    save_csv(OUTPUT_DIR, data)
    plot(OUTPUT_DIR, data)


if __name__ == "__main__":
    main()