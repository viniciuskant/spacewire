import sys
import os
import re
import glob
from collections import defaultdict

import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.patches as patches

import squarify

from dotenv import load_dotenv

load_dotenv()

BASE_PATH = f"{os.getenv('DC_DIR')}/current_run_spw/"
OUTPUT_DIR = "./results/area/spw"
THRESHOLD_PCT = 0.1

PLOT_DPI = 150
FIG_W = 14.0
FIG_H = 14.0

OUTPUT_CSV = "spw_area_summary_spw.csv"

AREA_REPORT = "3_inc_compile_area_full.rpt"

INSTANCE_GROUPS = {
    "g_codec": "CODEC",
    "g_port_arb": "Output Arbiter",
    "g_port_in": "Input Controller",
    "u_lookup": "Lookup",
    "u_mem": "Route Table | Registers",
    "u_port0": "Port 0",
    "u_rst_sys": "System Reset",
    "u_rst_tx": "TX Reset",
    "u_tc": "Tick Counter",
    "u_xbar": "Crossbar",
}

PATTERNS = [
    (re.compile(r"^g_codec\[\d+\]\.u_codec$"), "g_codec"),
    (re.compile(r"^g_port\[\d+\]\.u_arb$"),    "g_port_arb"),
    (re.compile(r"^g_port\[\d+\]\.u_in$"),     "g_port_in"),
    (re.compile(r"^u_lookup$"),                "u_lookup"),
    (re.compile(r"^u_mem$"),                   "u_mem"),
    (re.compile(r"^u_port0$"),                 "u_port0"),
    (re.compile(r"^u_rst_sys$"),               "u_rst_sys"),
    (re.compile(r"^u_rst_tx$"),                "u_rst_tx"),
    (re.compile(r"^u_tc$"),                    "u_tc"),
    (re.compile(r"^u_xbar$"),                  "u_xbar"),
]

TOP_PATTERN = re.compile(r"^sw_top_N_PORTS\d+$")

PALETTE = [
    "#9ecae1", "#a1d99b", "#fdd0a2", "#bcbddc", "#fc9272",
    "#c7e9c0", "#fee0d2", "#deebf7", "#e5f5e0", "#fde0dd",
]
OTHERS_COLOR = "#d9d9d9"


# Parsing
def parse_report(filepath):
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
    instances = defaultdict(float)
    labels = {}
    total = 0.0
    total_found = False

    for name, area in raw.items():
        if TOP_PATTERN.fullmatch(name):
            total = area
            total_found = True
            continue
        for pattern, group in PATTERNS:
            if pattern.fullmatch(name):
                instances[name] += area
                labels[name] = group
                break

    grouped = defaultdict(float)
    for inst, area in instances.items():
        grouped[INSTANCE_GROUPS[labels[inst]]] += area

    result = {"TOTAL": total}
    result.update(grouped)

    if not total_found:
        print(f"[warn] sem 'sw_top_N_PORTS*' em {os.path.basename(filepath)}")

    return result


# Descoberta
def discover_by_variant(base):
    folders = sorted(glob.glob(os.path.join(base, "N_PORTS_*", "*")))
    if not folders:
        raise SystemExit(
            f"Nenhuma pasta N_PORTS_*/mb* em: {base}\n"
            f"(verifique se RUN_DIR usa estrutura N_PORTS_X/mbY)"
        )

    by_variant = defaultdict(dict)
    for folder in folders:
        variant = os.path.basename(folder)
        if not (variant.startswith("mb") or variant == "nocg"):
            continue
        m_n = re.search(r"N_PORTS_(\d+)", folder)
        if not m_n:
            continue
        n = int(m_n.group(1))
        report = os.path.join(folder, "reports", AREA_REPORT)
        if not os.path.isfile(report):
            print(f"[skip] {variant} N={n}: relatório ausente: {report}")
            continue
        by_variant[variant][n] = report

    if not by_variant:
        raise SystemExit("Nenhum relatório válido encontrado.")

    return dict(by_variant)

def load_data(selected):
    data_by_n = {}
    for n, chosen in selected.items():
        if isinstance(chosen, list):
            runs = [parse_and_group(p) for p in chosen]
            names = set().union(*(r.keys() for r in runs))
            data_by_n[n] = {
                k: sum(r.get(k, 0.0) for r in runs) / len(runs)
                for k in names
            }
        else:
            data_by_n[n] = parse_and_group(chosen)
    return data_by_n


def print_summary(data_by_n):
    modules = sorted(set().union(*(set(d) for d in data_by_n.values())))
    ns = sorted(data_by_n)

    print("\n=== Área por bloco e N_PORTS (um^2) ===\n")
    print(f"{'Module':<32}" + "".join(f"N={n:<14}" for n in ns))
    for mod in modules:
        row = f"{mod:<32}"
        for n in ns:
            row += f"{data_by_n[n].get(mod, 0.0):<14.2f}"
        print(row)
    return modules


def save_csv(base, data_by_n, modules):
    data = {"Module": modules}
    for n in sorted(data_by_n):
        data[f"N_PORTS_{n}"] = [data_by_n[n].get(m, 0.0) for m in modules]
    out = os.path.join(base, OUTPUT_CSV)
    pd.DataFrame(data).to_csv(out, index=False)
    print(f"[ok] CSV: {out}")


# Treemap (figure)
def _font_size(dx, dy):
    a = dx * dy
    return 4.5 if a < 15 else 7.5 if a < 40 else 9 if a < 100 else 11.0 if a < 250 else 14.0 if a < 600 else 18.0


def _fmt_area(a):
    if a >= 1000: return f"{a:,.0f} µm²"
    if a >= 10:   return f"{a:.0f} µm²"
    if a >= 1:    return f"{a:.1f} µm²"
    return f"{a:.2f} µm²"


def _draw_treemap(ax, data, total, n_label):
    if squarify is None:
        raise SystemExit("Instale 'squarify': pip install squarify")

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
        ax.text(r["x"] + r["dx"] / 2, r["y"] + r["dy"] / 2,
                f"{name}\n{_fmt_area(area)}\n({pct:.1f}%)",
                ha="center", va="center", fontsize=_font_size(r["dx"], r["dy"]), zorder=3, clip_on=True,
        )

    ax.set_xlim(0, 100); ax.set_ylim(0, 100)
    ax.set_aspect("equal"); ax.axis("off")
    ax.set_title(
        f"N_PORTS = {n_label}   |   Total = {total:,.0f} µm²   |   {len(names)} blocos",
        fontsize=30, pad=10,
    )


def plot_each_n(base, data_by_n, variant=""):
    for n in sorted(data_by_n):
        data = data_by_n[n]
        total = data.get("TOTAL", 0.0)
        if total <= 0:
            total = sum(a for k, a in data.items() if k != "TOTAL")
            print(f"[warn] {variant} N_PORTS={n}: TOTAL inválido, usando soma = {total:.2f}")

        label = f"{variant} | N_PORTS = {n}" if variant else f"N_PORTS = {n}"

        fig, ax = plt.subplots(figsize=(FIG_W, FIG_H))
        _draw_treemap(ax, data, total, label)
        plt.tight_layout()

        out = os.path.join(base, f"spw_area_N{n}.png")
        plt.savefig(out, dpi=PLOT_DPI, bbox_inches="tight")
        plt.close(fig)
        print(f"[ok] Figura: {out}")


def main():
    global THRESHOLD_PCT
    base = BASE_PATH
    by_variant = discover_by_variant(base)

    print(f"\n=== Variantes encontradas: {', '.join(sorted(by_variant))} ===")
    for v in sorted(by_variant):
        print(f"  {v}: N_PORTS = {sorted(by_variant[v])}")

    cross_variant = {}  # {variant: {n: total_area}}

    for variant in sorted(by_variant):
        selected = by_variant[variant]
        out_dir = os.path.join(OUTPUT_DIR, variant)
        os.makedirs(out_dir, exist_ok=True)

        print(f"\n{'='*70}\n  Variante: {variant}   →   {out_dir}\n{'='*70}")

        data_by_n = load_data(selected)
        modules = print_summary(data_by_n)
        save_csv(out_dir, data_by_n, modules)
        plot_each_n(out_dir, data_by_n, variant=variant)

        cross_variant[variant] = {
            n: data_by_n[n].get("TOTAL", 0.0) for n in data_by_n
        }

    # Resumo cruzado: área TOTAL por N_PORTS em cada variante
    print("\n=== Cross-variant: Área TOTAL por N_PORTS (µm²) ===\n")
    all_ns = sorted(set().union(*(set(d) for d in cross_variant.values())))
    header = f"{'N_PORTS':<10}" + "".join(f"{v:<14}" for v in sorted(cross_variant))
    print(header)
    for n in all_ns:
        row = f"{n:<10}"
        for v in sorted(cross_variant):
            row += f"{cross_variant[v].get(n, 0.0):<14.2f}"
        print(row)


if __name__ == "__main__":
    main()
