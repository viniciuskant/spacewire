
import sys
import os
import re
import glob
import subprocess
from collections import defaultdict

import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

from dotenv import load_dotenv

load_dotenv()

BASE_PATH = "."
THRESHOLD_PCT = float(os.getenv("THRESHOLD_PCT", "0.1"))
Y_SCALE = os.getenv("Y_SCALE", "linear").lower()

PLOT_DPI = 150
FIG_W = 18.0
FIG_H_PER_N = 5.0

OUTPUT_CSV = "area_summary.csv"
OUTPUT_PNG = "area_comparison.png"
AUTO_OPEN = True

INSTANCE_GROUPS = {
    "g_codec": "CODEC",
    "g_port_arb": "ARB",
    "g_port_in": "SW in Ctrl",
    "u_lookup": "Lookup",
    "u_mem": "Route Table | Registers",
    "u_port0": "Port 0",
    "u_rst_sys": "System Reset",
    "u_rst_tx": "TX Reset",
    "u_tc": "Tick Counter",
    "u_xbar": "Crossbar",
}

PATTERNS = [
    (re.compile(r"^(g_codec\[\d+\]\.u_codec)(?:[/\.]|$)"), "g_codec"),
    (re.compile(r"^(g_port\[\d+\]\.u_arb)(?:[/\.]|$)"), "g_port_arb"),
    (re.compile(r"^(g_port\[\d+\]\.u_in)(?:[/\.]|$)"), "g_port_in"),
    (re.compile(r"^(u_lookup)(?:[/\.]|$)"), "u_lookup"),
    (re.compile(r"^(u_mem)(?:[/\.]|$)"), "u_mem"),
    (re.compile(r"^(u_port0)(?:[/\.]|$)"), "u_port0"),
    (re.compile(r"^(u_rst_sys)(?:[/\.]|$)"), "u_rst_sys"),
    (re.compile(r"^(u_rst_tx)(?:[/\.]|$)"), "u_rst_tx"),
    (re.compile(r"^(u_tc)(?:[/\.]|$)"), "u_tc"),
    (re.compile(r"^(u_xbar)(?:[/\.]|$)"), "u_xbar"),
]

TOP_PATTERN = re.compile(r"^sw_top_N_PORTS\d+$")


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

    for name, area in raw.items():

        if TOP_PATTERN.fullmatch(name):
            total = area
            continue

        for pattern, group in PATTERNS:
            match = pattern.match(name)

            if match:
                instance = match.group(1)
                instances[instance] += area
                labels[instance] = group
                break

    grouped = defaultdict(float)

    for instance, area in instances.items():
        label = INSTANCE_GROUPS[labels[instance]]
        grouped[label] += area

    result = {"TOTAL": total}
    result.update(grouped)

    print(f"\n[area] {os.path.basename(os.path.dirname(os.path.dirname(filepath)))}")

    for name, area in result.items():
        print(f"  {name:<30} {area:>14.2f}")

    return result


def collect(base):
    folders = sorted(
        glob.glob(os.path.join(base, "spw_*_N_PORTS_*"))
    )

    if not folders:
        raise SystemExit(
            f"Nenhuma pasta spw_*_N_PORTS_* encontrada em: {base}"
        )

    by_n = defaultdict(list)

    for folder in folders:
        match = re.search(r"N_PORTS_(\d+)", os.path.basename(folder))

        if not match:
            continue

        n = int(match.group(1))

        report = os.path.join(
            folder, "reports", "area_hierarchy.rpt"
        )

        if not os.path.isfile(report):
            print(f"[skip] Relatório ausente: {report}")
            continue

        by_n[n].append(parse_and_group(report))

    return by_n


def average_by_n(by_n):
    result = {}

    for n, runs in by_n.items():
        names = set().union(*(run.keys() for run in runs))

        result[n] = {
            name: sum(run.get(name, 0.0) for run in runs) / len(runs)
            for name in names
        }

    return result


def print_summary(avg):
    modules = sorted(
        set().union(*(set(data) for data in avg.values()))
    )

    ns = sorted(avg)

    print("\n=== Área por bloco e N_PORTS (µm²) ===\n")

    print(
        f"{'Module':<32}"
        + "".join(f"N={n:<14}" for n in ns)
    )

    for module in modules:
        row = f"{module:<32}"

        for n in ns:
            row += f"{avg[n].get(module, 0.0):<14.2f}"

        print(row)

    return modules


def save_csv(base, avg, modules):
    data = {"Module": modules}

    for n in sorted(avg):
        data[f"N_PORTS_{n}"] = [
            avg[n].get(module, 0.0) for module in modules
        ]

    output = os.path.join(base, OUTPUT_CSV)
    pd.DataFrame(data).to_csv(output, index=False)

    print(f"\n[ok] CSV: {output}")


def plot_all(base, avg, by_n):
    ns = sorted(avg)

    fig, axes = plt.subplots(
        len(ns), 1,
        figsize=(FIG_W, FIG_H_PER_N * len(ns)),
        squeeze=False
    )

    for ax, n in zip(axes[:, 0], ns):
        data = avg[n]
        total = data.get("TOTAL", 0.0)

        items = [
            (name, area)
            for name, area in data.items()
            if name != "TOTAL"
            and total > 0
            and 100.0 * area / total >= THRESHOLD_PCT
        ]

        items.sort(key=lambda x: -x[1])

        names = ["TOTAL"] + [name for name, _ in items]
        areas = [total] + [area for _, area in items]

        colors = ["#d62728"] + ["#1f77b4"] * len(items)

        ax.bar(
            range(len(names)),
            areas,
            color=colors,
            edgecolor="black",
            linewidth=0.4
        )

        ax.set_xticks(range(len(names)))
        ax.set_xticklabels(
            names, rotation=45, ha="right", fontsize=8
        )

        ax.set_ylabel("Área (µm²)")
        ax.set_title(
            f"N_PORTS = {n} | "
            f"{len(by_n[n])} síntese(s) | "
            "Área total por tipo de bloco"
        )

        if Y_SCALE == "log":
            ax.set_yscale("log")

        ax.grid(
            True,
            axis="y",
            alpha=0.3,
            which="both" if Y_SCALE == "log" else "major"
        )

        for i, area in enumerate(areas):
            ax.text(
                i, area, f"{area:.0f}",
                ha="center", va="bottom",
                fontsize=6, rotation=90
            )

    plt.tight_layout()

    output = os.path.join(base, OUTPUT_PNG)
    plt.savefig(output, dpi=PLOT_DPI, bbox_inches="tight")
    plt.close(fig)

    print(f"[ok] Gráfico: {output}")

    return output


def main():
    global THRESHOLD_PCT

    base = sys.argv[1] if len(sys.argv) > 1 else BASE_PATH

    if len(sys.argv) > 2:
        THRESHOLD_PCT = float(sys.argv[2])

    if Y_SCALE not in ("linear", "log"):
        raise SystemExit("Y_SCALE deve ser linear ou log.")

    if THRESHOLD_PCT < 0:
        raise SystemExit("THRESHOLD_PCT deve ser não negativo.")

    print(f"[i] BASE_PATH     = {base}")
    print(f"[i] THRESHOLD_PCT = {THRESHOLD_PCT}")
    print(f"[i] Y_SCALE       = {Y_SCALE}")

    by_n = collect(base)

    if not by_n:
        raise SystemExit("Nenhum relatório válido encontrado.")

    avg = average_by_n(by_n)

    modules = print_summary(avg)
    save_csv(".", avg, modules)

    png = plot_all(".", avg, by_n)

    if AUTO_OPEN:
        try:
            if sys.platform.startswith("linux"):
                subprocess.Popen(
                    ["xdg-open", png],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL
                )
            elif sys.platform == "darwin":
                subprocess.Popen(["open", png])
            elif sys.platform.startswith("win"):
                os.startfile(png)
        except Exception:
            pass


if __name__ == "__main__":
    main()
