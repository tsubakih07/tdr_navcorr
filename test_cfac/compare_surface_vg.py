"""Compare cfacs by the Doppler velocity (VG) of the surface echo, flight 20241008I1.

The surface hardly moves, so VG at the surface echo should be close to 0 when the
cfac is right. Land does not move at all; the sea surface moves with the wind.

For every downward ray of the flight the script finds the surface echo (peak of DBZ
near the surface) in the uncorrected sweeps. The gate does not depend on any cfac,
and every cfac is applied to the same gates:
    VG = VEL + ground_speed * y + vertical_velocity * z,   folded at the Nyquist velocity
(x, y, z) is the beam direction (right of track, along track, up) from the equations
of soloiv (Lee et al., "Mapping of the Airborne Doppler Radar Data"), with the cfac.
The sweeps in noaa/ and tdr_navcorr/ show that this reproduces the VG of soloiv
within 0.005 m/s.

Output (surface_vg/ next to this script):
    segments_vg.png      mean VG by flight segment
    time_vg.png          5-min mean VG through the flight
    coast_vg.png         (fore - aft)/2 while flying from land to sea on one heading
    wind_vg.png          (fore - aft)/2 against the wind along the track, low legs
    sweep_vg.png         VG along the sweeps of noaa/ and tdr_navcorr/ (10:02 UTC)
    segments_height.png  height of the surface echo by flight segment
    summary.txt          the numbers behind the figures (also printed)
    surface_echo.npz     surface echoes, read again by the next run

(fore - aft)/2 holds the motion of the surface along the track and opposite tilt
errors of fore and aft. (fore + aft)/2 is free of the horizontal motion of the surface.

Usage:
    ~/miniconda3/envs/noaa_tdr/bin/python compare_surface_vg.py
Options:
    --cfac NAME FORE AFT   compare these cfac files instead of NOAA and tdr_navcorr
                           (in soloiv units, altitude in km; repeat for each cfac, up to 3)
    --out DIR              other output directory
    --reread               read the sweeps again instead of surface_echo.npz (~30 s)
"""
import argparse
import os
import re
import warnings
from multiprocessing import Pool
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import netCDF4
import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
SWEEPS = (REPO / "data/raw/TDR/Milton/20241008I1/cfrad").resolve()  # TM/, TS/, no cfac applied
NOAA = REPO / "data/navcorr/noaa/2024"
SELECTED = REPO / "cases/20241008I1_C1/archive/selected"
DEFAULT_CFACS = [
    ("NOAA", NOAA / "cfac_43.fore", NOAA / "cfac_43.aft"),
    ("tdr_navcorr", SELECTED / "cfac.fore", SELECTED / "cfac.aft"),
]
NO_CFAC = "no cfac"


def hms(h, m=0, s=0.0):
    return 3600 * h + 60 * m + s


# Surface echoes used: clear peak, good signal, level flight, incidence angle < 41 deg
MIN_CONTRAST = 15.0     # dB above the echo 1.0-1.8 km higher up
MIN_SQI, MAX_WIDTH, MIN_DBZ = 0.8, 5.0, 25.0
MAX_ROLL = 3.0          # deg
MIN_DOWN = 0.75         # -z of the beam
MAX_VG = 5.0            # m/s, drops the few wrong velocities
# Low legs: the wind measured by the aircraft is a guide to the wind at the surface
LOW_START, LOW_ALT = hms(9, 40), 3500.0
PIECE = 300.0           # s, length of the pieces that are averaged
MIN_RAYS = 150          # per piece and antenna
TEST_SWEEP = {0: (hms(10, 2, 0.1), hms(10, 2, 4.2)),      # start and end of the sweeps
              1: (hms(10, 2, 1.2), hms(10, 2, 5.3))}      # in noaa/, tdr_navcorr/ (fore, aft)
CALIBRATION = (hms(8, 34), hms(8, 44))                    # leg 20241008I1_C1

COLUMNS = ("time side rot tilt roll pitch heading drift gs w alt lat lon rng "
           "dbz vel width sqi contrast wind_e wind_n nyquist").split()
SIDES = ("fore", "aft")

# All text is 12 pt on a 6 x 6 inch figure. To make a figure larger, scale
# FIGSIZE and FONTSIZE by the same factor.
FIGSIZE, FONTSIZE = (6, 6), 12
INK, INK2, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
STYLE = [dict(color="#f47230", marker="o"), dict(color="#257de0", marker="s"),
         dict(color="#00b894", marker="^")]
STYLE_NONE = dict(color="#9c9c9c", marker="D")
plt.rcParams.update({
    "figure.figsize": FIGSIZE, "font.size": FONTSIZE, "axes.titlesize": FONTSIZE,
    "figure.titlesize": FONTSIZE, "text.color": INK, "axes.labelcolor": INK2,
    "axes.edgecolor": AXIS, "xtick.color": INK2, "ytick.color": INK2,
    "axes.titlelocation": "left", "axes.spines.top": False, "axes.spines.right": False,
    "grid.color": GRID, "grid.linewidth": 0.8, "axes.axisbelow": True,
    "figure.constrained_layout.w_pad": 0.1, "legend.frameon": False, "savefig.dpi": 300,
})


# ----------------------------------------------------------------------
# Surface echoes
# ----------------------------------------------------------------------
def read_sweep(job):
    """One row (COLUMNS) per ray of a sweep file with an echo near the surface."""
    side, path = job
    with netCDF4.Dataset(path) as nc:
        def get(name):
            return np.ma.filled(np.ma.asarray(nc[name][:]).astype(float), np.nan)
        start = netCDF4.num2date(0, nc["time"].units)
        time = get("time") + hms(start.hour, start.minute, start.second)
        ray = {name: get(var) for name, var in dict(
            rot="rotation", tilt="tilt", roll="roll", pitch="pitch", heading="heading",
            drift="drift", w="vertical_velocity", alt="altitude", lat="latitude",
            lon="longitude").items()}
        speed = np.hypot(get("eastward_velocity"), get("northward_velocity"))
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", RuntimeWarning)      # sweeps without wind
            wind = np.nanmean(get("eastward_wind")), np.nanmean(get("northward_wind"))
        nyquist = float(np.ma.asarray(nc["nyquist_velocity"][:]).flat[0])
        down = -np.sin(np.deg2rad(get("elevation")))
        rng, dbz, vel, width, sqi = (get(v) for v in ("range", "DBZ", "VEL", "WIDTH", "SQI"))
    gate = rng[1] - rng[0]
    rows = []
    for i in np.where(down > 0.5)[0]:
        # search +/-500 m in height, +/-300 m in range around the expected surface
        center, margin = ray["alt"][i] / down[i], 500 / down[i] + 300
        first, last = np.searchsorted(rng, [max(center - margin, 600), center + margin])
        if last - first < 5 or last >= len(rng) - 2 or not np.isfinite(dbz[i, first:last]).any():
            continue
        j = first + int(np.nanargmax(dbz[i, first:last]))
        peak = dbz[i, j - 1:j + 2]
        if j in (first, last - 1) or not np.isfinite(peak).all() or not np.isfinite(vel[i, j]):
            continue
        curve = peak[0] - 2 * peak[1] + peak[2]
        shift = np.clip(0.5 * (peak[0] - peak[2]) / curve, -0.5, 0.5) if curve else 0.0
        above = dbz[i, max(j - int(1800 / down[i] / gate), 0):
                    max(j - int(1000 / down[i] / gate), 1)]
        above = np.where(np.isfinite(above), above, -20.0)       # missing = no echo
        rows.append([time[i], side, ray["rot"][i], ray["tilt"][i], ray["roll"][i],
                     ray["pitch"][i], ray["heading"][i], ray["drift"][i], speed[i],
                     ray["w"][i], ray["alt"][i], ray["lat"][i], ray["lon"][i],
                     rng[j] + shift * gate, peak[1], vel[i, j], width[i, j], sqi[i, j],
                     peak[1] - above.max(), *wind, nyquist])
    return np.array(rows, dtype=float).reshape(-1, len(COLUMNS))


def read_flight(cache, reread):
    source = f"{SWEEPS} {MIN_CONTRAST} {MIN_SQI} {MAX_WIDTH} {MIN_DBZ}"
    if cache.exists() and not reread:
        with np.load(cache) as saved:
            if list(saved["columns"]) == COLUMNS and str(saved["source"]) == source:
                print(f"surface echoes from {cache} (--reread to read the sweeps again)")
                return saved["rows"]
    jobs = [(side, f) for side, sub in enumerate(("TM", "TS"))
            for f in sorted((SWEEPS / sub).glob("cfrad.*.nc"))]
    if not jobs:
        raise SystemExit(f"no cfrad.*.nc in {SWEEPS}/TM and TS")
    print(f"reading {len(jobs)} sweeps in {SWEEPS} ...")
    with Pool(max(1, (os.cpu_count() or 2) - 3)) as pool:
        rows = np.concatenate(pool.map(read_sweep, jobs, chunksize=20))
    keep = ((rows[:, COLUMNS.index("contrast")] > MIN_CONTRAST)
            & (rows[:, COLUMNS.index("sqi")] > MIN_SQI)
            & (rows[:, COLUMNS.index("width")] < MAX_WIDTH)
            & (rows[:, COLUMNS.index("dbz")] > MIN_DBZ))
    rows = rows[keep]
    np.savez_compressed(cache, rows=rows, columns=COLUMNS, source=source)
    return rows


def over_land(lat, lon):
    """Natural Earth 1:10m land (cartopy downloads it once); lakes count as land."""
    import cartopy.io.shapereader as shapereader
    import shapely
    area = shapely.box(lon.min(), lat.min(), lon.max(), lat.max())
    shapes = shapereader.Reader(shapereader.natural_earth("10m", "physical", "land"))
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", RuntimeWarning)
        land = shapely.union_all([g.intersection(area) for g in shapes.geometries()
                                  if g.intersects(area)])
    shapely.prepare(land)
    return shapely.contains_xy(land, lon, lat)


# ----------------------------------------------------------------------
# cfac
# ----------------------------------------------------------------------
TERMS = ("range_delay_corr pressure_alt_corr ew_gndspd_corr vert_vel_corr heading_corr "
         "roll_corr pitch_corr drift_corr rot_angle_corr tilt_corr").split()


def read_cfac(path):
    values = {m[1]: float(m[2]) for m in
              re.finditer(r"^\s*(\w+)\s*=\s*(\S+)", Path(path).read_text(), re.M)}
    if "tilt_corr" not in values:
        raise SystemExit(f"{path}: not a cfac file")
    if abs(values.get("pressure_alt_corr", 0.0)) > 1:
        raise SystemExit(f"{path}: pressure_alt_corr is over 1 km; give the version in km")
    return {term: values.get(term, 0.0) for term in TERMS}


def apply_cfac(d, pair):
    """VG and height above sea level of the surface echo, and the beam direction."""
    c = {term: np.array([pair[0][term], pair[1][term]])[d["side"]] for term in TERMS}
    pitch = np.deg2rad(d["pitch"] + c["pitch_corr"])
    drift = np.deg2rad(d["drift"] + c["drift_corr"])
    rot = np.deg2rad(d["rot"] + c["rot_angle_corr"] + d["roll"] + c["roll_corr"])
    tilt = np.deg2rad(d["tilt"] + c["tilt_corr"])
    sin, cos = np.sin, np.cos
    x = (cos(rot) * sin(drift) * cos(tilt) * sin(pitch)
         + cos(drift) * sin(rot) * cos(tilt) - sin(drift) * cos(pitch) * sin(tilt))
    y = (-cos(rot) * cos(drift) * cos(tilt) * sin(pitch)
         + sin(drift) * sin(rot) * cos(tilt) + cos(pitch) * cos(drift) * sin(tilt))
    z = cos(pitch) * cos(tilt) * cos(rot) + sin(pitch) * sin(tilt)
    vg = (d["vel"] + (d["gs"] + c["ew_gndspd_corr"]) * y + (d["w"] + c["vert_vel_corr"]) * z)
    vg = (vg + d["nyquist"]) % (2 * d["nyquist"]) - d["nyquist"]
    height = (d["alt"] + 1000 * c["pressure_alt_corr"]
              + (d["rng"] + c["range_delay_corr"]) * z)
    return vg, height, (x, y, z)


# ----------------------------------------------------------------------
# Averages
# ----------------------------------------------------------------------
def side_means(value, mask, side):
    return np.array([value[mask & (side == s)].mean() for s in (0, 1)])


def pieces(d, mask, length=PIECE, min_rays=MIN_RAYS):
    """Masks of the pieces of `length` s with enough rays of both antennas."""
    number = np.floor(d["time"] / length).astype(int)
    out = []
    for i in np.unique(number[mask]):
        m = mask & (number == i)
        if min((d["side"][m] == 0).sum(), (d["side"][m] == 1).sum()) >= min_rays:
            out.append(m)
    return out


def surface_motion(d, vg0, beam0, along, right, parts):
    """VG caused by the motion of the sea surface, from a least-squares fit of the
    VG without cfac: 4 angle errors, and a surface that moves with a fixed fraction
    of the wind, turned by a fixed angle. Needs legs with different headings."""
    x, y, _ = beam0
    zero = {t: 0.0 for t in TERMS}
    step = 0.1
    columns = []
    for pair in (({**zero, "tilt_corr": step}, zero), (zero, {**zero, "tilt_corr": step}),
                 ({**zero, "pitch_corr": step},) * 2, ({**zero, "drift_corr": step},) * 2):
        columns.append(-d["gs"] * (apply_cfac(d, pair)[2][1] - y) / step)
    motion = np.column_stack([x * right + y * along, -x * along + y * right])
    model = np.column_stack(columns + [motion])
    a = sum(model[m].T @ model[m] / m.sum() for m in parts)
    b = sum(model[m].T @ vg0[m] / m.sum() for m in parts)
    fit = np.linalg.solve(a, b)
    return motion @ fit[4:], fit


# ----------------------------------------------------------------------
# Figures
# ----------------------------------------------------------------------
def save(fig, path):
    fig.savefig(path, facecolor="white")
    plt.close(fig)
    print(f"wrote {path}")


def signed(value):
    return f"{value:+.2f}".replace("-", "−")


def heading(fig, text):
    fig.suptitle(text, x=0.01, ha="left")


def plot_segments(table, names, styles, title, xlabel, path):
    """table[segment][name] = (fore, aft)"""
    fig, axes = plt.subplots(1, 2, sharex=True, sharey=True, layout="constrained")
    rows = np.arange(len(table))
    for s, ax in enumerate(axes):
        ax.axvline(0, color=INK2, lw=1.2)
        for name, shift in zip(names, 0.2 * (np.arange(len(names)) - (len(names) - 1) / 2)):
            ax.plot([table[seg][name][s] for seg in table], rows + shift, ls="none", ms=9,
                    mec="white", mew=1, label=name, **styles[name])
        ax.set_title(SIDES[s])
        ax.set_xlabel(xlabel)
        ax.grid(True, axis="x")
        ax.margins(x=0.12)
        for i in rows[:-1]:
            ax.axhline(i + 0.5, color=GRID, lw=0.8)
        ax.tick_params(axis="y", length=0)
        ax.xaxis.set_major_locator(plt.MaxNLocator(4, steps=[1, 2, 5, 10]))
    axes[0].set_yticks(rows, list(table))
    axes[0].set_ylim(len(table) - 0.5, -0.5)
    fig.legend(*axes[0].get_legend_handles_labels(), loc="outside lower center",
               ncols=len(names), columnspacing=1.2, handletextpad=0.2)
    heading(fig, title)
    save(fig, path)


def clock_axis(ax, step):
    lo, hi = ax.get_xlim()
    ticks = np.arange(np.ceil(lo / step) * step, hi + 1, step)
    ax.set_xticks(ticks, [f"{int(t // 3600):02d}:{int(t % 3600 // 60):02d}" for t in ticks])


def plot_time(times, means, land_time, names, styles, path):
    fig, axes = plt.subplots(2, 1, sharex=True, sharey=True, layout="constrained")
    for s, ax in enumerate(axes):
        ax.axvspan(*land_time, color="#efefef", lw=0)
        ax.axvspan(*CALIBRATION, color="#cce3fd", lw=0)
        ax.axhline(0, color=INK2, lw=1.2)
        for name in names:
            ax.plot(times, means[name][:, s], ls="none", ms=6, mec="white", mew=0.6,
                    label=name, **styles[name])
        ax.set_title(SIDES[s])
        ax.set_ylabel("m/s")
        ax.grid(True, axis="y")
    clock_axis(axes[1], 3600)
    axes[1].set_xlabel("UTC")
    handles, labels = axes[0].get_legend_handles_labels()
    handles += [plt.Rectangle((0, 0), 1, 1, color=c) for c in ("#efefef", "#cce3fd")]
    fig.legend(handles, labels + ["land", "calibration leg"], loc="outside lower center",
               ncols=len(handles) if len(handles) < 5 else 3, columnspacing=1.0,
               handletextpad=0.3, handlelength=1.0)
    heading(fig, "VG of the surface echo, 5-min means")
    save(fig, path)


def plot_coast(times, is_land, half, names, styles, path):
    fig, ax = plt.subplots(layout="constrained")
    ax.axhline(0, color=INK2, lw=1.2)
    coast = 0.5 * (times[is_land].max() + times[~is_land].min())
    ax.axvline(coast, color=INK2, lw=1.2, ls=(0, (4, 4)))
    for name in names:
        ax.plot(times, half[name], ms=8, mec="white", mew=0.8, lw=1.2, label=name,
                **styles[name])
    ax.margins(y=0.16)
    top = ax.get_ylim()[1]
    ax.text(coast - 40, top, "land", ha="right", va="top", color=INK2)
    ax.text(coast + 40, top, "sea", ha="left", va="top", color=INK2)
    clock_axis(ax, 600)
    ax.set_xlabel("UTC")
    ax.set_ylabel("(fore − aft)/2 of VG (m/s)")
    ax.grid(True, axis="y")
    fig.legend(*ax.get_legend_handles_labels(), loc="outside lower center", ncols=len(names))
    heading(fig, "From land to sea on one heading, 1-min means\n"
                 "(an antenna angle error cannot change at the coast)")
    save(fig, path)


def plot_wind(wind, half, names, styles, path):
    fig, ax = plt.subplots(layout="constrained")
    ax.axhline(0, color=INK2, lw=1.2)
    ax.axvline(0, color=INK2, lw=1.2)
    x = np.array([wind.min(), wind.max()])
    for name in names:
        slope, offset = np.polyfit(wind, half[name], 1)
        ax.plot(x, slope * x + offset, color=styles[name]["color"], lw=2)
        ax.plot(wind, half[name], ls="none", ms=8, mec="white", mew=0.8,
                label=f"{name}: {signed(offset)} m/s at zero wind", **styles[name])
    ax.set_xlabel("wind along the track at flight level (m/s)")
    ax.set_ylabel("(fore − aft)/2 of VG (m/s)")
    ax.grid(True)
    fig.legend(*ax.get_legend_handles_labels(), loc="outside lower left")
    heading(fig, "Low sea legs, 5-min means\n(tailwind > 0; 0 m/s at zero wind is expected)")
    save(fig, path)


def plot_sweep(rot, side, values, names, styles, path):
    fig, axes = plt.subplots(2, 1, sharex=True, sharey=True, layout="constrained")
    for s, ax in enumerate(axes):
        ax.axhline(0, color=INK2, lw=1.2)
        for name in names:
            v = values[name][side == s]
            ax.plot(rot[side == s], v, ls="none", ms=6, mec="white", mew=0.6,
                    label=name, **styles[name])
        ax.set_title(SIDES[s] + ", mean " + ", ".join(
            f"{name} {signed(values[name][side == s].mean())}" for name in names))
        ax.set_ylabel("m/s")
        ax.grid(True)
    axes[1].set_xlabel("beam from nadir (deg, right of track > 0)")
    fig.legend(*axes[0].get_legend_handles_labels(), loc="outside lower center",
               ncols=len(names))
    heading(fig, "VG of the surface echo, sweeps of test_cfac\n"
                 "2024-10-08 10:02 UTC (turning, roll 10°)")
    save(fig, path)


# ----------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--cfac", nargs=3, action="append", metavar=("NAME", "FORE", "AFT"),
                        help="cfac to compare: name, fore file, aft file (altitude in km); "
                             "repeat for each cfac, up to 3 (default: NOAA and tdr_navcorr)")
    parser.add_argument("--out", type=Path, default=HERE / "surface_vg",
                        help="output directory (default: surface_vg/ next to this script)")
    parser.add_argument("--reread", action="store_true",
                        help="read the sweeps again instead of surface_echo.npz")
    args = parser.parse_args()
    cfacs = args.cfac or DEFAULT_CFACS
    names = [c[0] for c in cfacs]
    if len(set(names)) != len(names) or NO_CFAC in names or len(names) > len(STYLE):
        parser.error(f"give 1 to {len(STYLE)} cfacs with different names (not '{NO_CFAC}')")
    pairs = {NO_CFAC: ({t: 0.0 for t in TERMS},) * 2}
    pairs.update({name: (read_cfac(fore), read_cfac(aft)) for name, fore, aft in cfacs})
    styles = {NO_CFAC: STYLE_NONE, **dict(zip(names, STYLE))}
    everything = [NO_CFAC] + names
    args.out.mkdir(parents=True, exist_ok=True)

    # The echoes do not depend on the cfac: keep one copy, next to the default output
    cache = HERE / "surface_vg" / "surface_echo.npz"
    cache.parent.mkdir(exist_ok=True)
    rows = read_flight(cache, args.reread)
    d = dict(zip(COLUMNS, rows.T))
    d["side"] = d["side"].astype(int)
    time, side = d["time"], d["side"]

    vg, height = {}, {}
    for name, pair in pairs.items():
        vg[name], height[name], beam = apply_cfac(d, pair)
        if name == NO_CFAC:
            beam0 = beam
    x, y, z = beam0
    track = np.deg2rad(d["heading"] + d["drift"])
    along = d["wind_e"] * np.sin(track) + d["wind_n"] * np.cos(track)
    right = d["wind_e"] * np.cos(track) - d["wind_n"] * np.sin(track)
    north = (y * np.cos(track) - x * np.sin(track)) * d["rng"]
    east = (x * np.cos(track) + y * np.sin(track)) * d["rng"]
    land = over_land(d["lat"] + north / 111200,
                     d["lon"] + east / (111200 * np.cos(np.deg2rad(d["lat"]))))

    # Same rays for every cfac
    usable = (-z > MIN_DOWN) & np.all([np.abs(v) < MAX_VG for v in vg.values()], axis=0)
    level = usable & (np.abs(d["roll"]) < MAX_ROLL)
    florida = level & land & (time < hms(8, 30))
    low = level & ~land & (time > LOW_START) & (d["alt"] < LOW_ALT) & np.isfinite(along)
    test = usable & np.where(side == 0, (time >= TEST_SWEEP[0][0]) & (time <= TEST_SWEEP[0][1]),
                             (time >= TEST_SWEEP[1][0]) & (time <= TEST_SWEEP[1][1]))
    segments = {
        "10:02 sweeps\n(test_cfac)": test,
        "land\n(Florida)": florida,
        "calibration\nleg C1": level & ~land & (time >= CALIBRATION[0]) & (time < CALIBRATION[1]),
        "7 km legs\nafter C1": level & ~land & (time >= CALIBRATION[1]) & (time < hms(9, 28)),
        "low sea legs\n(09:40-13:35)": low,
    }

    # ---- numbers and figures
    text = [f"VG of the surface echo, {SWEEPS}", ""]
    for name, fore, aft in cfacs:
        text += [f"cfac {name}: {fore}", f"     {' ' * len(name)}  {aft}"]
    head = " ".join(f"{name:>16s}" for name in everything)
    means = {seg: {n: side_means(vg[n], m, side) for n in everything}
             for seg, m in segments.items()}
    tops = {seg: {n: np.array([np.median(height[n][m & (side == s)]) for s in (0, 1)])
                  for n in everything} for seg, m in segments.items()}
    for title, table, form in (("mean VG, m/s (fore / aft)", means, "{:+.2f} / {:+.2f}"),
                               ("median height of the surface echo, m above sea level "
                                "(fore / aft)", tops, "{:+.0f} / {:+.0f}")):
        text += ["", title, f"{'':28s} {'rays':>7s} {head}"]
        for seg, m in segments.items():
            label = seg.replace("\n", " ")
            text.append(f"{label:28s} {m.sum():7d} " + " ".join(
                f"{form.format(*table[seg][n]):>16s}" for n in everything))

    parts = pieces(d, low)
    motion, fit = surface_motion(d, vg[NO_CFAC], beam0, along, right, parts)
    text += ["", f"low sea legs, rms of the {len(parts)} 5-min means of fore and aft, m/s",
             f"{'':36s} {head}"]
    for label, minus in (("as measured", 0.0), ("without the motion of the surface *", motion)):
        text.append(f"{label:36s} " + " ".join(
            f"{np.sqrt(np.mean([side_means(vg[n] - minus, m, side) ** 2 for m in parts])):16.2f}"
            for n in everything))
    text += [f"* fitted together with 4 angle errors: {100 * np.hypot(*fit[4:]):.1f}% of the "
             f"flight-level wind, turned {np.degrees(np.arctan2(fit[5], fit[4])):+.0f} deg"]

    plot_segments(means, everything, styles, "Mean VG of the surface echo (0 is best)", "m/s",
                  args.out / "segments_vg.png")
    plot_segments(tops, everything, styles, "Height of the surface echo (0 is best)",
                  "m above sea level", args.out / "segments_height.png")

    before = level & (time < CALIBRATION[0])
    coast = [(True, m) for m in pieces(d, before & land, 60)] + \
            [(False, m) for m in pieces(d, before & ~land, 60)]
    coast.sort(key=lambda item: time[item[1]].mean())
    land_time = [time[m] for flag, m in coast if flag]
    flight = pieces(d, level)
    plot_time(np.array([time[m].mean() for m in flight]),
              {n: np.array([side_means(vg[n], m, side) for m in flight]) for n in names},
              (land_time[0].min(), land_time[-1].max()), names, styles,
              args.out / "time_vg.png")

    def half(name, mask):
        fore, aft = side_means(vg[name], mask, side)
        return (fore - aft) / 2

    on_land = np.array([flag for flag, _ in coast])
    plot_coast(np.array([time[m].mean() for _, m in coast]), on_land,
               {n: np.array([half(n, m) for _, m in coast]) for n in names}, names, styles,
               args.out / "coast_vg.png")
    text += ["", "(fore - aft)/2 of VG from land to sea, m/s", f"{'UTC':12s} {'':4s} " +
             " ".join(f"{n:>16s}" for n in names)]
    for flag, m in coast:
        t = time[m].mean()
        text.append(f"{int(t // 3600):02d}:{int(t % 3600 // 60):02d}        "
                    f"{'land' if flag else 'sea':4s} " +
                    " ".join(f"{half(n, m):+16.2f}" for n in names))

    plot_wind(np.array([along[m].mean() for m in parts]),
              {n: np.array([half(n, m) for m in parts]) for n in names}, names, styles,
              args.out / "wind_vg.png")
    nadir = np.rad2deg(np.arctan2(x, -z))
    plot_sweep(nadir[test], side[test], {n: vg[n][test] for n in names}, names, styles,
               args.out / "sweep_vg.png")

    (args.out / "summary.txt").write_text("\n".join(text) + "\n")
    print("\n" + "\n".join(text))


if __name__ == "__main__":
    main()
