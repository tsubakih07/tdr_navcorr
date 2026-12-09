"""Plot the per-round cfac corrections (archive/cfac.foreN, archive/cfac.aftN)
to check whether they converge toward zero, and the cumulative cfac
(archive/cfac.foreN_total_m, archive/cfac.aftN_total_m; altitude terms in m;
older runs named them ..._total).

Upper part: correction of each round, fore (top) and aft (bottom).
x = round, y = correction of that round (symlog scale, so both the large
round-1 values and the small later values are visible). Parameters that
are 0 in every round of both radars are drawn as one gray line.
Lower part: cumulative cfac after each round, one panel per parameter that
is not always 0 (linear scale in its own unit), fore and aft together.

The title starts with the case name (CASE in archive_dir/config.sh).

Usage:
    python plot_cfac.py cases/<case>/archive [output.png]
"""
import re
import sys
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.lines import Line2D

if len(sys.argv) < 2:
    sys.exit(__doc__)
ARCHIVE = Path(sys.argv[1])
OUTPUT = Path(sys.argv[2]) if len(sys.argv) > 2 else ARCHIVE / "cfac_convergence.png"


def case_name(archive):
    """CASE of the config that 1_prepare_swp.sh saved, or "" if none."""
    config = archive / "config.sh"
    if config.is_file():
        for line in config.read_text().splitlines():
            m = re.match(r'\s*CASE="?([^"\s]+)"?', line)
            if m:
                return m.group(1)
    return ""


CASE = case_name(ARCHIVE)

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


def load(radar, suffix=""):
    pat = re.compile(rf"cfac\.{radar}(\d+){suffix}")
    found = sorted((int(m.group(1)), p) for p in ARCHIVE.glob(f"cfac.{radar}*")
                   if (m := pat.fullmatch(p.name)))
    return [n for n, _ in found], [read_cfac(p) for _, p in found]


data = {r: load(r) for r in ("fore", "aft")}
totals = {r: load(r, "_total(?:_m)?") for r in ("fore", "aft")}
params = list(data["fore"][1][0].keys())  # 16 parameters, file order

nonzero = [p for p in params
           if any(v[p] != 0 for r in data for v in data[r][1])]
zero = [p for p in params if p not in nonzero]
color_of = {p: COLORS[i % len(COLORS)] for i, p in enumerate(nonzero)}

plt.rcParams["font.size"] = 12
ncol_tot = 3
nrow_tot = -(-len(nonzero) // ncol_tot)
fig = plt.figure(figsize=(10, 7 + 2.4 * nrow_tot), layout="constrained")
sub_round, sub_total = fig.subfigures(2, 1, height_ratios=(7, 2.4 * nrow_tot))
axes = sub_round.subplots(2, 1, sharex=True, sharey=True)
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

sub_round.supylabel("correction of the round (symlog)", fontsize=12)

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
sub_round.suptitle((f"{CASE}: " if CASE else "")
                   + "cfac corrections per round: converging to 0?\n"
                   f"(gray band = |value| < {LINTHRESH}, linear inside)",
                   fontsize=14)

# cumulative cfac: one small panel per parameter, fore solid / aft dashed
tax = sub_total.subplots(nrow_tot, ncol_tot, sharex=True, squeeze=False).ravel()
STYLE = {"fore": dict(ls="-", marker="o", mfc=None),
         "aft": dict(ls="--", marker="s", mfc="white")}
for ax, p in zip(tax, nonzero):
    last = []
    # one line when fore and aft are the same in every round
    same = [v[p] for v in totals["fore"][1]] == [v[p] for v in totals["aft"][1]]
    for radar in (("fore",) if same else ("fore", "aft")):
        rounds, vals = totals[radar]
        st = STYLE[radar]
        ax.plot(rounds, [v[p] for v in vals], color=color_of[p], lw=1.8,
                ls=st["ls"], marker=st["marker"], ms=5, mew=1.5,
                mfc=st["mfc"] or color_of[p], mec=color_of[p])
        last.append(f"{'fore = aft' if same else radar} {vals[-1][p]:+.3f}")
    ax.set_title(f"{p.removesuffix('_corr')} [{UNITS.get(p, 'deg')}]\n"
                 f"round {rounds[-1]}: " + ", ".join(last),
                 loc="left", fontsize=9, color="#191919")
    ax.tick_params(labelsize=9)
    ax.yaxis.get_major_formatter().set_useOffset(False)
    ax.grid(True, axis="y", color="#dddddd", lw=0.6)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
for ax in tax[len(nonzero):]:
    ax.set_visible(False)
for ax in tax[-ncol_tot:]:
    ax.set_xlabel("Round", fontsize=10)
    ax.set_xticks(totals["fore"][0])
sub_total.suptitle("cumulative cfac after each round (archive/cfac.*N_total_m)",
                   fontsize=14)
sub_total.legend([Line2D([], [], color="#666666", ls="-", marker="o", ms=5),
                  Line2D([], [], color="#666666", ls="--", marker="s", ms=5,
                         mfc="white")],
                 ["fore", "aft"], loc="outside upper right", ncol=2,
                 frameon=False, fontsize=9)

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
