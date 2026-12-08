"""Plot the per-round cfac corrections (archive/cfac.foreN, archive/cfac.aftN)
to check whether they converge toward zero.

Top panel: fore, bottom panel: aft. x = round, y = correction of that round
(symlog scale, so both the large round-1 values and the small later values
are visible). Parameters that are 0 in every round of both radars are drawn
as one gray line.

Usage:
    python plot_cfac.py [archive_dir] [output.png]
"""
import re
import sys
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.lines import Line2D

ARCHIVE = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parent / "archive"
OUTPUT = Path(sys.argv[2]) if len(sys.argv) > 2 else ARCHIVE / "cfac_convergence.png"

UNITS = {
    "range_delay_corr": "m",
    "pressure_alt_corr": "m",
    "radar_alt_corr": "m",
    "longitude_corr": "deg",
    "latitude_corr": "deg",
    "ew_gndspd_corr": "m/s",
    "ns_gndspd_corr": "m/s",
    "vert_vel_corr": "m/s",
}  # all others: deg

# categorical palette, fixed order (dataviz reference palette, light mode)
COLORS = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac",
          "#008a17", "#6a4ce2", "#ec4647"]
ZERO_COLOR = "#b0b0b0"
LINTHRESH = 0.01  # cfac values are written with 3 decimals


def read_cfac(path):
    vals = {}
    for line in path.read_text().splitlines():
        m = re.match(r"\s*(\w+)\s*=\s*(\S+)", line)
        if m:
            vals[m.group(1)] = float(m.group(2))
    return vals


def load(radar):
    files = [p for p in ARCHIVE.glob(f"cfac.{radar}*")
             if re.fullmatch(rf"cfac\.{radar}\d+", p.name)]
    files.sort(key=lambda p: int(p.name[len(f"cfac.{radar}"):]))
    rounds = [int(p.name[len(f"cfac.{radar}"):]) for p in files]
    return rounds, [read_cfac(p) for p in files]


data = {r: load(r) for r in ("fore", "aft")}
params = list(data["fore"][1][0].keys())  # 16 parameters, file order

nonzero = [p for p in params
           if any(v[p] != 0 for r in data for v in data[r][1])]
zero = [p for p in params if p not in nonzero]
color_of = {p: COLORS[i % len(COLORS)] for i, p in enumerate(nonzero)}

plt.rcParams["font.size"] = 12
fig, axes = plt.subplots(2, 1, figsize=(10, 7), sharex=True, sharey=True,
                         layout="constrained")
for ax, radar in zip(axes, ("fore", "aft")):
    rounds, vals = data[radar]
    ax.axhspan(-LINTHRESH, LINTHRESH, color="#e8e8e8", zorder=0)
    ax.axhline(0, color="#666666", lw=0.8, zorder=1)
    if zero:
        ax.plot(rounds, [0] * len(rounds), color=ZERO_COLOR, lw=2, marker="o",
                ms=6, zorder=2,
                label=f"{len(zero)} params = 0 in all rounds")
    for p in nonzero:
        y = [v[p] for v in vals]
        unit = UNITS.get(p, "deg")
        ax.plot(rounds, y, color=color_of[p], lw=2, marker="o", ms=7,
                mec="white", mew=1.5, zorder=3,
                label=f"{p.removesuffix('_corr')} [{unit}]")
    ax.set_yscale("symlog", linthresh=LINTHRESH)
    ax.grid(True, which="major", axis="y", color="#dddddd", lw=0.6)
    ax.set_title(f"{radar}  (archive/cfac.{radar}N)", loc="left",
                 fontsize=12, color="#191919")
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)

axes[-1].set_xlabel("Round")
axes[-1].set_xticks(data["fore"][0])
axes[-1].set_xlim(min(data["fore"][0]) - 0.3, max(data["fore"][0]) + 0.9)

fig.supylabel("correction of the round (symlog)", fontsize=12)

# legend beside the top panel; names of the always-0 parameters beside the
# bottom panel (as a legend, so the layout makes room for them)
axes[0].legend(loc="upper left", bbox_to_anchor=(1.02, 1), frameon=False,
               fontsize=9)
if zero:
    blank = [Line2D([], [], ls="none")] * len(zero)
    axes[1].legend(blank, [p.removesuffix("_corr") for p in zero],
                   title="always 0 (gray line):", title_fontsize=9,
                   loc="upper left", bbox_to_anchor=(1.02, 1), ncol=2,
                   handlelength=0, handletextpad=0, columnspacing=1.0,
                   frameon=False, fontsize=9, labelcolor="#666666")
fig.suptitle("cfac corrections per round: converging to 0?\n"
             f"(gray band = |value| < {LINTHRESH}, linear inside)",
             fontsize=14)

# direct labels: last value of each series, nudged apart (in points) so
# they do not overlap; the layout is fixed first so the positions are final
fig.canvas.draw()
fig.set_layout_engine("none")
for ax, radar in zip(axes, ("fore", "aft")):
    rounds, vals = data[radar]
    to_pt = 72 / fig.dpi
    pts = sorted((ax.transData.transform((rounds[-1], vals[-1][p]))[1] * to_pt, p)
                 for p in nonzero)
    placed = []
    for ypt, p in pts:
        ypos = max(ypt, placed[-1] + 9) if placed else ypt
        placed.append(ypos)
        ax.annotate(f"{vals[-1][p]:+.3f}", (rounds[-1], vals[-1][p]),
                    xytext=(8, ypos - ypt), textcoords="offset points",
                    va="center", fontsize=8, color="#191919")
fig.savefig(OUTPUT, dpi=150)
print(f"saved {OUTPUT}")
