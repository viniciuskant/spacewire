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
OUTPUT_DIR = "./results/power"
THRESHOLD_PCT = 0.1

PLOT_DPI = 150
FIG_W = 14.0
FIG_H = 14.0

OUTPUT_CSV = "spw_power_summary.csv"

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
    (re.compile(r"^(g_codec\[\d+\][\./]u_codec)$"), "g_codec"),
    (re.compile(r"^(g_port\[\d+\][\./]u_arb)$"), "g_port_arb"),
    (re.compile(r"^(g_port\[\d+\][\./]u_in)$"), "g_port_in"),
    (re.compile(r"^(u_lookup)$"), "u_lookup"),
    (re.compile(r"^(u_mem)$"), "u_mem"),
    (re.compile(r"^(u_port0)$"), "u_port0"),
    (re.compile(r"^(u_rst_sys)$"), "u_rst_sys"),
    (re.compile(r"^(u_rst_tx)$"), "u_rst_tx"),
    (re.compile(r"^(u_tc)$"), "u_tc"),
    (re.compile(r"^(u_xbar)$"), "u_xbar"),
]

TOP_PATTERN = re.compile(r"^sw_top_N_PORTS\d+$")

PALETTE = [
    "#9ecae1", "#a1d99b", "#fdd0a2", "#bcbddc", "#fc9272",
    "#c7e9c0", "#fee0d2", "#deebf7", "#e5f5e0", "#fde0dd",
]
OTHERS_COLOR = "#d9d9d9"


def parse_power_report(filepath):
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
    instances = defaultdict(float)
    labels = {}
    matched_raw_names = set()
    total = 0.0
    total_found = False

    for name, pwr in raw.items():
        if TOP_PATTERN.fullmatch(name):
            total = pwr
            total_found = True
            continue
        for pattern, group in PATTERNS:
            m = pattern.match(name)
            if m:
                inst = m.group(1)
                instances[inst] = pwr
                labels[inst] = group
                matched_raw_names.add(name)
                break

    grouped = defaultdict(float)
    for inst, pwr in instances.items():
        grouped[INSTANCE_GROUPS[labels[inst]]] += pwr

    unmapped_others = {
        name: pwr for name, pwr in top_children.items()
        if name not in matched_raw_names
    }

    result = {"TOTAL": total, "_UNMAPPED_OTHERS_": unmapped_others}
    result.update(grouped)

    if not total_found:
        print(f"[warn] sem 'sw_top_N_PORTS*' em {os.path.basename(filepath)}")

    return result, unit


def discover_by_n(base):
    folders = sorted(glob.glob(os.path.join(base, "N_PORTS_*")))
    if not folders:
        raise SystemExit(f"Nenhuma pasta N_PORTS_* em: {base}")

    candidates = {}
    for folder in folders:
        m = re.search(r"N_PORTS_(\d+)", os.path.basename(folder))
        if not m:
            continue
        n = int(m.group(1))
        report = os.path.join(folder, "reports", "3_inc_compile_power_full.rpt")
        if not os.path.isfile(report):
            print(f"[skip] relatório ausente: {report}")
            continue
        candidates[n] = report

    if not candidates:
        raise SystemExit("Nenhum relatório válido encontrado.")

    return candidates


def load_data(selected):
    data_by_n = {}
    detected_unit = "mW"
    for n, chosen in selected.items():
        if isinstance(chosen, list):
            parsed = [parse_and_group(p) for p in chosen]
            runs = [p[0] for p in parsed]
            detected_unit = parsed[0][1]
            names = set().union(*(set(k for k in r.keys() if k != "_UNMAPPED_OTHERS_") for r in runs))
            data_by_n[n] = {
                k: sum(r.get(k, 0.0) for r in runs) / len(runs)
                for k in names
            }
            data_by_n[n]["_UNMAPPED_OTHERS_"] = {}
        else:
            data_by_n[n], detected_unit = parse_and_group(chosen)
    return data_by_n, detected_unit


def print_summary(data_by_n, unit):
    modules = sorted(
        set().union(*(set(k for k in d.keys() if k != "_UNMAPPED_OTHERS_") for d in data_by_n.values()))
    )
    ns = sorted(data_by_n)

    print(f"\n=== Potência Total por bloco e N_PORTS ({unit}) ===\n")
    print(f"{'Module':<32}" + "".join(f"N={n:<14}" for n in ns))
    for mod in modules:
        row = f"{mod:<32}"
        for n in ns:
            val = data_by_n[n].get(mod, 0.0)
            if isinstance(val, (int, float)):
                row += f"{val:<14.4f}"
        print(row)

    print(f"\n=== Detalhamento dos Módulos em 'Others' ({unit}) ===")
    for n in ns:
        data = data_by_n[n]
        total = data.get("TOTAL", 0.0)
        unmapped = data.get("_UNMAPPED_OTHERS_", {})

        print(f"\n[N_PORTS = {n}]")
        if unmapped:
            for name, pwr in sorted(unmapped.items(), key=lambda x: -x[1]):
                pct = (100.0 * pwr / total) if total > 0 else 0.0
                print(f"  - [Não mapeado em PATTERNS] {name:<35} : {pwr:.4f} {unit} ({pct:.2f}%)")
        else:
            print("  - Todos os blocos de primeiro nível estão mapeados em PATTERNS.")

        numeric_items = [
            (mod, pwr)
            for mod, pwr in data.items()
            if mod not in ("TOTAL", "_UNMAPPED_OTHERS_")
            and isinstance(pwr, (int, float))
        ]
        for mod, pwr in sorted(numeric_items, key=lambda x: -x[1]):
            pct = (100.0 * pwr / total) if total > 0 else 0.0
            if 0 < pct < THRESHOLD_PCT:
                print(f"  - [Abaixo de {THRESHOLD_PCT}%]         {mod:<35} : {pwr:.4f} {unit} ({pct:.2f}%)")

    return modules


def save_csv(base, data_by_n, modules):
    data = {"Module": modules}
    for n in sorted(data_by_n):
        data[f"N_PORTS_{n}"] = [data_by_n[n].get(m, 0.0) for m in modules]
    out = os.path.join(base, OUTPUT_CSV)
    pd.DataFrame(data).to_csv(out, index=False)
    print(f"\n[ok] CSV: {out}")


# Treemap (figure)
def _font_size(dx, dy):
    a = dx * dy
    return 4.5 if a < 15 else 7.5 if a < 40 else 9 if a < 100 else 11.0 if a < 250 else 14.0 if a < 600 else 18.0


def _fmt_power(p, unit):
    if p >= 100:  return f"{p:,.1f} {unit}"
    if p >= 10:   return f"{p:.2f} {unit}"
    if p >= 1:    return f"{p:.3f} {unit}"
    return f"{p:.4f} {unit}"


def _draw_treemap(ax, data, total, n_label, unit):
    if squarify is None:
        raise SystemExit("Instale 'squarify': pip install squarify")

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
            ha="center", va="center", fontsize=_font_size(r["dx"], r["dy"]), zorder=3, clip_on=True,
        )

    ax.set_xlim(0, 100)
    ax.set_ylim(0, 100)
    ax.set_aspect("equal")
    ax.axis("off")
    ax.set_title(
        f"N_PORTS = {n_label}   |   Total = {_fmt_power(total, unit)}   |   {len(names)} blocos",
        fontsize=30, pad=10,
    )


def plot_each_n(base, data_by_n, unit):
    for n in sorted(data_by_n):
        data = data_by_n[n]
        total = data.get("TOTAL", 0.0)
        if total <= 0:
            total = sum(
                p for k, p in data.items()
                if k not in ("TOTAL", "_UNMAPPED_OTHERS_") and isinstance(p, (int, float))
            )
            print(f"[warn] N_PORTS={n}: TOTAL inválido, usando soma = {total:.4f}")

        fig, ax = plt.subplots(figsize=(FIG_W, FIG_H))
        _draw_treemap(ax, data, total, n, unit)
        plt.tight_layout()

        out = os.path.join(base, f"spw_power_N{n}.png")
        plt.savefig(out, dpi=PLOT_DPI, bbox_inches="tight")
        plt.close(fig)
        print(f"[ok] Figura: {out}")


def main():
    base = BASE_PATH
    selected = discover_by_n(base)
    data_by_n, unit = load_data(selected)

    modules = print_summary(data_by_n, unit)
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    save_csv(OUTPUT_DIR, data_by_n, modules)
    plot_each_n(OUTPUT_DIR, data_by_n, unit)


if __name__ == "__main__":
    main()

