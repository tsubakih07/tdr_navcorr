"""Step 0: find candidate calibration legs in one TDR flight.

Reads the CfRadial sweep files of a whole flight (fore and aft) and tests
every window of 10 minutes (by default; one start per minute) against the
conditions of a calibration leg (docs/user_guide.md, section 4), a short
stretch of straight-and-level flight used for the navigation correction:

    straight      the track (direction over the ground) changes by at most
                  5 deg in the window; the heading may change more, with the
                  drift angle, and is shown for information
    smooth        |roll| stays within 5 deg
    level         altitude changes by at most 60 m
    high enough   at least 2.0 km above the surface (Cai et al. 2018
                  suggest about 3 km or more)
    surface echo  at least half of the rays that point 30 deg or more below
                  the horizon see the surface at 40 dBZ or more (near the range
                  where the beam meets the surface)
    little rain   at most 30% of the gates 1 km or more above the surface,
                  within 15 km, reach 20 dBZ
    no echo at    no sweep with more than 500 gates with echo within 5 km
    flight level  of the aircraft on near-horizontal rays: the in-situ
                  points of cns_eldo_cai, which holds at most 500 per sweep
                  and gets its corrections wrong past that
                  (docs/why_period_matters.md)
    both radars   no gap longer than 30 s in the fore or the aft sweeps

It ranks the windows that meet all of them by a score (each value over its
limit, summed: track change, altitude change, rain, missing surface echo,
flight-level echo, and roll spread over 1 deg; lower is better), keeps the
best windows that do not overlap, draws them on the flight track and the
time series, and prints the config values (configs/<case>.sh) for each.

The candidates are a starting point, not a decision: look at the sweeps of a
candidate in HawkEye or soloiv before you use it (docs/user_guide.md,
section 4).

Usage:
    python 0_find_period.py <flight_dir> [options]
    python 0_find_period.py <flight_dir> --check "2024-10-08 09:18:00"

    <flight_dir>  a flight directory of the noaa_tdr data, e.g.
                  ~/git/noaa_tdr/data/raw/TDR/Milton/20241008H1, with
                  cfrad/TM/ and cfrad/TS/  CfRadial sweep files (any depth)
                                           with DBZ, and SQI, WIDTH and VEL
                                           for the flight-level echo
                  TM/ and TS/              Sigmet RAW files (for RAW_DIRS)
    --check START tests the window that starts at START (UTC) as well, and
                  marks it in the plot (dashed)

Output, in periods/<flight>/ (or --out):
    candidates.png    flight track, time series and candidate windows
    candidates.txt    the candidates, their values and config values
    C<k>_fore.txt, C<k>_aft.txt
                      sweep files of candidate k, for HawkEye -f $(cat ...)
    sweeps.npz        per-sweep values read from the files (cache; use
                      --refresh to read the files again)

Run it with a python that has numpy, netCDF4 and matplotlib (cartopy is
used for the coastlines if present), e.g. ~/miniconda3/envs/noaa_tdr/bin/python.
"""
import argparse
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

NAV_DIR = Path(__file__).resolve().parent
CACHE_VERSION = 4

# Curtain: time-height section of DBZ from the rays nearest nadir and zenith
H_BOT, H_TOP, H_STEP = -0.5e3, 12.0e3, 100.0  # m (MSL)
N_H = int(round((H_TOP - H_BOT) / H_STEP))

# Surface echo: rays at least 30 deg below the horizon; the strongest gate
# within SURF_HALF_WIDTH of the range where the beam meets the surface
SURF_SIN_EL = -np.sin(np.radians(30.0))
SURF_HALF_WIDTH = 500.0  # m
SURF_DBZ = 40.0          # dBZ: a clear surface echo
# Rain: gates at least RAIN_MIN_HAGL above the surface, within RAIN_RANGE
RAIN_MIN_HAGL = 1000.0           # m
RAIN_RANGE = (1000.0, 15000.0)   # m
RAIN_DBZ = 20.0                  # dBZ
# Echo at flight level: the gates that cns_eldo_cai keeps for its in-situ
# comparison, with its tests (cns_eldo_cai.f and params/DATA_cns_template):
# past the first INSITU_SKIP gates, within INSITU_RANGE of the aircraft, on
# rays with |sin(elevation)| < INSITU_SIN_EL; ref_min(d) <= DBZ <= 60 dBZ
# with ref_min = INSITU_REF10 + 20 log10(d / 10 km); NCP (here SQI) >= 0.25;
# SW (WIDTH) <= 5 m/s; VEL not 0. cns_eldo_cai holds at most 500 per sweep
# (docs/why_period_matters.md). These counts match the dVINSITU_npts of its
# logs within a few points.
INSITU_SKIP = 5                  # gates (GATES TO DISMISS: 1 2 3 4 5)
INSITU_RANGE = 5000.0            # m (dmax_insitu)
INSITU_SIN_EL = 0.1              # (selhinsitu_max)
INSITU_REF10, INSITU_REF_MAX = 5.0, 60.0   # dBZ (REF_min at 10 km, REF_max)
INSITU_NCP_MIN, INSITU_SW_MAX = 0.25, 5.0  # (xncp_min, sw_max)
INSITU_FIELDS = ("SQI", "WIDTH", "VEL")


# ----------------------------------------------------------------------
# Reading the sweep files
# ----------------------------------------------------------------------
def time_base(units):
    """Epoch seconds of 'seconds since YYYY-MM-DDTHH:MM:SSZ'."""
    m = re.match(r"seconds since (\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d):(\d\d)", units)
    if not m:
        raise ValueError(f"time units not understood: {units}")
    return datetime(*map(int, m.groups()), tzinfo=timezone.utc).timestamp()


def sin_elevation(rot, tilt, roll, pitch):
    """Sine of the earth-relative elevation of each ray (Lee et al. 1994).

    rot: rotation angle from zenith, tilt, roll, pitch (deg). The files'
    `elevation` holds the tilt, not the earth-relative elevation.
        z / r = cos(P) cos(tau) cos(theta + R) + sin(P) sin(tau)
    """
    rot, tilt, roll, pitch = (np.radians(np.asarray(a, dtype=float))
                              for a in (rot, tilt, roll, pitch))
    return (np.cos(pitch) * np.cos(tilt) * np.cos(rot + roll)
            + np.sin(pitch) * np.sin(tilt))


def circ_mean_deg(a):
    a = np.radians(a)
    return np.degrees(np.arctan2(np.nanmean(np.sin(a)), np.nanmean(np.cos(a)))) % 360.0


def read_sweep(path):
    """Per-sweep summary of one CfRadial sweep file (None if unreadable)."""
    import netCDF4

    def read(ds, name, dtype=float):
        # netCDF4 applies scale_factor/add_offset and masks _FillValue
        return np.ma.filled(ds[name][:].astype(dtype), np.nan)

    try:
        with netCDF4.Dataset(path) as ds:
            t = read(ds, "time") + time_base(ds["time"].units)
            r = read(ds, "range")
            g = {v: read(ds, v) for v in
                 ("latitude", "longitude", "altitude", "altitude_agl",
                  "heading", "roll", "pitch", "drift", "track", "rotation", "tilt")}
            dbz = read(ds, "DBZ", np.float32)
            q = {v: read(ds, v, np.float32) for v in INSITU_FIELDS if v in ds.variables}
    except Exception as exc:  # noqa: BLE001 - report and skip the file
        print(f"Warning: skipped {path}: {exc}", file=sys.stderr)
        return None
    for v in g:
        g[v][g[v] <= -9990] = np.nan  # -9999 without a _FillValue attribute

    agl_rays = np.where(np.isfinite(g["altitude_agl"]) & (g["altitude_agl"] > 0),
                        g["altitude_agl"], g["altitude"])
    sin_el = sin_elevation(g["rotation"], g["tilt"], g["roll"], g["pitch"])

    # surface echo: strongest gate near the range where the beam meets the surface
    peaks, offsets = [], []
    for i in np.where(sin_el < SURF_SIN_EL)[0]:
        r_s = agl_rays[i] / -sin_el[i]
        sel = np.where(np.abs(r - r_s) <= SURF_HALF_WIDTH)[0]
        if sel.size and np.isfinite(dbz[i, sel]).any():
            j = sel[np.nanargmax(dbz[i, sel])]
            peaks.append(dbz[i, j])
            offsets.append(r[j] - r_s)
    peaks = np.array(peaks)

    # rain: gates well above the surface, within RAIN_RANGE
    hagl = agl_rays[:, None] + r[None, :] * sin_el[:, None]
    in_rng = (r >= RAIN_RANGE[0]) & (r <= RAIN_RANGE[1])
    above = (hagl >= RAIN_MIN_HAGL) & in_rng[None, :]

    # curtain: the rays nearest nadir and zenith, binned in height (MSL)
    prof = np.full(N_H, -np.inf)
    if np.isfinite(sin_el).any():
        for i in (int(np.nanargmin(sin_el)), int(np.nanargmax(sin_el))):
            h = g["altitude"][i] + r * sin_el[i]
            k = np.floor((h - H_BOT) / H_STEP).astype(int)
            ok = (k >= 0) & (k < N_H) & np.isfinite(dbz[i])
            np.maximum.at(prof, k[ok], dbz[i, ok])
    prof[~np.isfinite(prof)] = np.nan

    # echo at flight level: the in-situ points of cns_eldo_cai (-1: a field
    # is missing)
    n_insitu = -1
    if len(q) == len(INSITU_FIELDS):
        rays = np.abs(sin_el) < INSITU_SIN_EL
        gates = (np.arange(r.size) >= INSITU_SKIP) & (r > 0) & (r <= INSITU_RANGE)
        with np.errstate(invalid="ignore", divide="ignore"):
            ref_min = INSITU_REF10 + 20.0 * np.log10(r / 10000.0)
            ok = ((dbz >= ref_min) & (dbz <= INSITU_REF_MAX)
                  & (q["SQI"] >= INSITU_NCP_MIN) & (q["WIDTH"] <= INSITU_SW_MAX)
                  & np.isfinite(q["VEL"]) & (q["VEL"] != 0))
        n_insitu = int((ok & rays[:, None] & gates[None, :]).sum())

    name = os.path.basename(path)
    m = re.search(r"_([A-Z0-9]+)-(TM|TS)_", name)
    return {
        "path": str(path),
        "aircraft": m.group(1) if m else "",
        "side": 0 if "-TM_" in name else 1 if "-TS_" in name else -1,
        "t0": float(np.nanmin(t)), "t1": float(np.nanmax(t)),
        "lat": float(np.nanmean(g["latitude"])), "lon": float(np.nanmean(g["longitude"])),
        "alt": float(np.nanmean(g["altitude"])), "agl": float(np.nanmean(agl_rays)),
        "heading": float(circ_mean_deg(g["heading"])),
        "track": float(circ_mean_deg(g["track"])),
        "roll": float(np.nanmean(g["roll"])),
        "roll_absmax": float(np.nanmax(np.abs(g["roll"]))),
        "pitch": float(np.nanmean(g["pitch"])),
        "n_down": int(peaks.size), "n_surf": int((peaks >= SURF_DBZ).sum()),
        "surf_offset": float(np.median(offsets)) if offsets else np.nan,
        "n_above": int(above.sum()), "n_rain": int((above & (dbz >= RAIN_DBZ)).sum()),
        "n_insitu": n_insitu,
        "profile": prof,
    }


SCALARS = ("side", "t0", "t1", "lat", "lon", "alt", "agl", "heading", "track", "roll",
           "roll_absmax", "pitch", "n_down", "n_surf", "surf_offset",
           "n_above", "n_rain", "n_insitu")


def find_sweep_files(flight_dir):
    files = []
    for side in ("TM", "TS"):
        d = flight_dir / "cfrad" / side
        if d.is_dir():
            files += sorted(str(p) for p in d.rglob("cfrad.*.nc"))
    return files


RADX_FIELDS = "-field DBZ -field VEL -field WIDTH -field SQI"


def load_sweeps(flight_dir, cache, refresh, jobs):
    """Per-sweep table of the flight, from the cache if it is current."""
    files = find_sweep_files(flight_dir)
    if not files:
        sys.exit(f"Error: no CfRadial sweep files in {flight_dir}/cfrad/TM or TS.\n"
                 "Convert the Sigmet RAW files of the flight first, e.g.\n"
                 f"  RadxConvert -cfradial {RADX_FIELDS} -outdir {flight_dir}/cfrad/TM "
                 f"-f {flight_dir}/TM/*.RAW*\n  (and the same for TS)")
    signature = np.array([CACHE_VERSION, len(files), files[0], files[-1]], dtype=object)
    if cache.is_file() and not refresh:
        z = np.load(cache, allow_pickle=True)
        if "signature" in z.files and list(z["signature"]) == list(signature):
            print(f"Read {len(z['t0'])} sweeps from {cache} (--refresh to read the files again)")
            return {k: z[k] for k in z.files}
    print(f"Reading {len(files)} sweep files with {jobs} processes...")
    with ProcessPoolExecutor(max_workers=jobs) as ex:
        rows = [r for r in ex.map(read_sweep, files, chunksize=32) if r is not None]
    rows.sort(key=lambda r: r["t0"])
    sw = {k: np.array([r[k] for r in rows]) for k in SCALARS}
    sw["path"] = np.array([r["path"] for r in rows])
    sw["aircraft"] = np.array(sorted({r["aircraft"] for r in rows if r["aircraft"]}))
    sw["profile"] = np.stack([r["profile"] for r in rows]).astype(np.float16)
    sw["signature"] = signature
    cache.parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(cache, **sw)
    print(f"Saved the per-sweep values to {cache}")
    return sw


# ----------------------------------------------------------------------
# Windows
# ----------------------------------------------------------------------
# (metric, test, option, format of the value, unit)
CRITERIA = [
    ("track_change", "<=", "max_track", "{:.1f}", "deg"),
    ("roll_max", "<=", "max_roll", "{:.1f}", "deg"),
    ("alt_change", "<=", "max_alt_change", "{:.0f}", "m"),
    ("agl_min_km", ">=", "min_agl", "{:.2f}", "km"),
    ("surface", ">=", "min_surface", "{:.2f}", ""),
    ("rain", "<=", "max_rain", "{:.2f}", ""),
    ("insitu_max", "<=", "max_insitu", "{:.0f}", "pts"),
    ("gap_max", "<=", "max_gap", "{:.0f}", "s"),
]
LABELS = {
    "track_change": "track change", "roll_max": "|roll| max",
    "alt_change": "altitude change", "agl_min_km": "lowest AGL",
    "surface": "surface echo", "rain": "rain", "gap_max": "longest gap",
    "insitu_max": "flight-level echo",
}


def evaluate(sw, start, length):
    """Values of the window [start, start + length) (epoch s); None if no data."""
    t = sw["tmid"]
    m = (t >= start) & (t < start + length)
    if m.sum() < 10:
        return None
    def change(a):  # largest minus smallest angle, across 0/360
        a = a[np.isfinite(a)]
        a = np.degrees(np.unwrap(np.radians(a)))
        return float(a.max() - a.min()) if a.size else np.nan

    gaps = []
    for side in (0, 1):
        ts = np.sort(t[m & (sw["side"] == side)])
        gaps.append(np.diff(np.concatenate([[start], ts, [start + length]])).max())
    n_down = sw["n_down"][m].sum()
    n_insitu = sw["n_insitu"][m]
    return {
        "heading_change": change(sw["heading"][m]),
        "track_change": change(sw["track"][m]),
        "roll_max": float(np.nanmax(sw["roll_absmax"][m])),
        "roll_sd": float(np.nanstd(sw["roll"][m])),
        "alt_change": float(np.nanmax(sw["alt"][m]) - np.nanmin(sw["alt"][m])),
        "alt_km": float(np.nanmean(sw["alt"][m])) / 1e3,
        "agl_km": float(np.nanmean(sw["agl"][m])) / 1e3,
        "agl_min_km": float(np.nanmin(sw["agl"][m])) / 1e3,
        "surface": float(sw["n_surf"][m].sum() / n_down) if n_down else np.nan,
        "rain": float(sw["n_rain"][m].sum() / max(1, sw["n_above"][m].sum())),
        # largest count of in-situ points in a sweep (nan: not known)
        "insitu_max": float(n_insitu.max()) if (n_insitu >= 0).all() else np.nan,
        "gap_max": float(max(gaps)),
        "lat": float(np.nanmean(sw["lat"][m])), "lon": float(np.nanmean(sw["lon"][m])),
        "n_fore": int((m & (sw["side"] == 0)).sum()),
        "n_aft": int((m & (sw["side"] == 1)).sum()),
    }


def failed(v, crit):
    """Names of the criteria that the window values v do not meet."""
    out = []
    for key, test, opt, _, _ in CRITERIA:
        x, lim = v[key], getattr(crit, opt)
        if key == "insitu_max" and not np.isfinite(x):
            continue  # files without SQI, WIDTH or VEL: not tested (warned)
        ok = np.isfinite(x) and (x <= lim if test == "<=" else x >= lim)
        if not ok:
            out.append(key)
    return out


def score(v, crit):
    return (v["track_change"] / crit.max_track
            + v["alt_change"] / crit.max_alt_change
            + v["rain"] / crit.max_rain
            + (1 - v["surface"]) / max(1 - crit.min_surface, 0.05)
            + np.nan_to_num(v["insitu_max"]) / crit.max_insitu
            + v["roll_sd"] / 1.0)


def scan(sw, crit):
    """Evaluate every window; return starts, values, pass flags and scores."""
    length, step = crit.window * 60, crit.step * 60
    first = np.ceil(sw["tmid"].min() / 60) * 60
    starts = np.arange(first, sw["tmid"].max() - length + 1, step)
    vals = [evaluate(sw, s, length) for s in starts]
    keep = [i for i, v in enumerate(vals) if v is not None]
    starts = starts[keep]
    vals = [vals[i] for i in keep]
    ok = np.array([not failed(v, crit) for v in vals], dtype=bool)
    sc = np.array([score(v, crit) if o else np.inf for v, o in zip(vals, ok)])
    return starts, vals, ok, sc


def pick_candidates(starts, ok, sc, crit):
    """Best passing windows that do not overlap, with their passing span."""
    length, step = crit.window * 60, crit.step * 60
    chosen = []
    for i in np.argsort(sc):
        if not ok[i] or len(chosen) >= crit.top:
            break
        if all(abs(starts[i] - starts[j]) >= length for j in chosen):
            chosen.append(int(i))
    out = []
    for i in chosen:
        a = b = i  # consecutive passing starts around i
        while a > 0 and ok[a - 1] and starts[a] - starts[a - 1] <= step + 1:
            a -= 1
        while b < len(starts) - 1 and ok[b + 1] and starts[b + 1] - starts[b] <= step + 1:
            b += 1
        out.append({"index": i, "span": (starts[a], starts[b] + length)})
    return out


def passing_spans(starts, ok, crit):
    """Time spans covered by passing windows (merged)."""
    length = crit.window * 60
    spans = []
    for s in starts[ok]:
        if spans and s <= spans[-1][1]:
            spans[-1][1] = max(spans[-1][1], s + length)
        else:
            spans.append([s, s + length])
    return spans


# ----------------------------------------------------------------------
# Text output
# ----------------------------------------------------------------------
def utc(s, fmt="%Y-%m-%d %H:%M:%S"):
    return datetime.fromtimestamp(s, timezone.utc).strftime(fmt)


def describe(v, crit, indent="    "):
    lines = []
    bad = failed(v, crit)
    for key, test, opt, fmt, unit in CRITERIA:
        lim = getattr(crit, opt)
        if not np.isfinite(v[key]) and key == "insitu_max":
            lines.append(f"{indent}n/a  {LABELS[key]:17s} {'':>11s}"
                         f" (needs SQI, WIDTH and VEL in the files)")
            continue
        mark = "FAIL" if key in bad else "ok  "
        lines.append(f"{indent}{mark} {LABELS[key]:17s} {fmt.format(v[key]):>7s} {unit:3s}"
                     f" ({test} {lim:g})")
    lines.append(f"{indent}     heading change {v['heading_change']:.1f} deg, roll sd {v['roll_sd']:.2f} deg,"
                 f" altitude {v['alt_km']:.2f} km MSL / {v['agl_km']:.2f} km AGL,")
    lines.append(f"{indent}     sweeps fore {v['n_fore']}, aft {v['n_aft']}")
    return lines


def config_text(flight_dir, case, start, end, lat, lon):
    """Config lines in the form of configs/20241008I1_example.sh."""
    s = str(flight_dir)
    home = str(Path.home())
    i = s.find("/data/raw/")
    lines = []
    if i > 0:
        base = s[:i]
        if base.startswith(home):
            base = "${HOME}" + base[len(home):]
        lines.append(f'BASE_DIR="{base}"')
        dirs = [f'"${{BASE_DIR}}/{s[i + 1:]}/{x}"' for x in ("TM", "TS")]
    else:
        dirs = [f'"{flight_dir / x}"' for x in ("TM", "TS")]
    lines += [f'CASE="{case}"', "RAW_DIRS=(", *(f"    {d}" for d in dirs), ")",
              f'START_TIME="{utc(start)}"', f'END_TIME="{utc(end)}"',
              f'LAT_ORIGIN="{lat:.2f}"', f'LON_ORIGIN="{lon:.2f}"']
    for x in ("TM", "TS"):
        if not (flight_dir / x).is_dir():
            lines.append(f"# Warning: no Sigmet RAW directory {flight_dir / x}")
    return lines


def show_path(p):
    rel = os.path.relpath(p)
    return rel if not rel.startswith("..") else str(p)


# ----------------------------------------------------------------------
# Plot
# ----------------------------------------------------------------------
TEXT = "#191919"
TEXT2 = "#666666"
GRID = "#e2e2e2"
SERIES = ["#257de0", "#f47230"]          # categorical slots 1-2
TRACK = "#9c9c9c"
PASS_BAND, PASS_LINE = "#e3effc", "#9dc8f7"
CAND_BAND, CAND_LINE = "#b6d5f8", "#1b64be"
RAMP = ["#e0ffff", "#aaffff", "#55a0ff", "#7ee55b", "#4ecc43", "#2eb239",
        "#ffff66", "#ffcc66", "#ff884c", "#cc3d3d", "#ed00ed", "#8967cd"]
DBZ_LEVELS = list(range(0, 61, 5))       # 0-60 dBZ every 5 dBZ: 12 bins, one per RAMP color


def to_dt(s):
    return np.asarray(np.asarray(s) * 1e3, dtype="datetime64[ms]")


def running_mean(x, n):
    ok = np.isfinite(x)
    k = np.ones(n)
    num = np.convolve(np.where(ok, x, 0.0), k, "same")
    den = np.convolve(ok.astype(float), k, "same")
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.where(den > 0, num / den, np.nan)


def plot(sw, crit, starts, vals, ok, cands, check, flight, out_png):
    import warnings

    import matplotlib
    matplotlib.use("Agg")
    # shapely warns about invalid values in Natural Earth polygons; harmless
    warnings.filterwarnings("ignore", category=RuntimeWarning, module="shapely")
    import matplotlib.dates as mdates
    import matplotlib.pyplot as plt
    from matplotlib.colors import BoundaryNorm, ListedColormap
    from matplotlib.lines import Line2D
    from matplotlib.patches import Patch

    plt.rcParams.update({"font.size": 10, "axes.edgecolor": TEXT2,
                         "axes.labelcolor": TEXT, "xtick.color": TEXT2,
                         "ytick.color": TEXT2, "axes.titlecolor": TEXT})
    t = sw["tmid"]
    x = to_dt(t)
    length = crit.window * 60
    spans = passing_spans(starts, ok, crit)

    fig = plt.figure(figsize=(16, 12), layout="constrained")
    gs = fig.add_gridspec(6, 2, width_ratios=(1.0, 1.45), height_ratios=(1, 1, 1, 1, 1, 1.6))
    gs_left = gs[:, 0].subgridspec(2, 1, height_ratios=(3, 1.3))

    # --- map -------------------------------------------------------
    try:
        import cartopy.crs as ccrs
        import cartopy.feature as cfeature
        ax_map = fig.add_subplot(gs_left[0], projection=ccrs.PlateCarree())
        ax_map.add_feature(cfeature.LAND.with_scale("50m"), facecolor="#f3f3f3", zorder=0)
        ax_map.coastlines("50m", color="#bdbdbd", linewidth=0.7, zorder=1)
        gl = ax_map.gridlines(draw_labels=True, color=GRID, linewidth=0.6)
        gl.top_labels = gl.right_labels = False
        kw = {"transform": ccrs.PlateCarree()}
    except Exception:  # noqa: BLE001 - no cartopy (or its data): plain axes
        ax_map = fig.add_subplot(gs_left[0])
        ax_map.set_xlabel("longitude (deg)")
        ax_map.set_ylabel("latitude (deg)")
        ax_map.grid(True, color=GRID, linewidth=0.6)
        kw = {}
    lon, lat = sw["lon"], sw["lat"]
    ax_map.plot(lon, lat, color=TRACK, lw=1.0, zorder=2, **kw)
    for a, b in spans:
        m = (t >= a) & (t < b)
        ax_map.plot(lon[m], lat[m], color=PASS_LINE, lw=4, solid_capstyle="round", zorder=3, **kw)
    # (the map is in PlateCarree, so its data coordinates are lon, lat)
    for k, c in enumerate(cands, 1):
        s = starts[c["index"]]
        m = (t >= s) & (t < s + length)
        ax_map.plot(lon[m], lat[m], color=CAND_LINE, lw=6, solid_capstyle="round", zorder=4, **kw)
        idx = np.where(m)[0]
        j = idx[len(idx) // 2]
        ax_map.annotate(f"C{k}", (lon[j], lat[j]), xytext=(8, 8), textcoords="offset points",
                        fontsize=11, fontweight="bold", color=TEXT, zorder=6)
    if check is not None:
        m = (t >= check) & (t < check + length)
        ax_map.plot(lon[m], lat[m], color=TEXT, lw=1.5, ls="--", zorder=5, **kw)
    # time marks every hour
    for s in np.arange(np.ceil(t[0] / 3600) * 3600, t[-1], 3600):
        j = int(np.argmin(np.abs(t - s)))
        ax_map.plot(lon[j], lat[j], "o", ms=4, color=TEXT2, zorder=5, **kw)
        ax_map.annotate(utc(s, "%H:%M"), (lon[j], lat[j]), xytext=(4, -10),
                        textcoords="offset points", fontsize=8, color=TEXT2)
    ax_map.plot(lon[0], lat[0], "^", ms=8, color=TEXT, zorder=6, **kw)
    pad = 0.4
    if kw:
        ax_map.set_extent([np.nanmin(lon) - pad, np.nanmax(lon) + pad,
                           np.nanmin(lat) - pad, np.nanmax(lat) + pad], crs=kw["transform"])
    handles = [Line2D([], [], color=TRACK, lw=1.0, label="flight track"),
               Line2D([], [], color=PASS_LINE, lw=4, label="meets all criteria"),
               Line2D([], [], color=CAND_LINE, lw=6, label="candidate C1, C2, ..."),
               Line2D([], [], color=TEXT, marker="^", ls="none", label=f"start {utc(t[0], '%H:%M')}"),
               Line2D([], [], color=TEXT2, marker="o", ms=4, ls="none", label="every hour (UTC)")]
    if check is not None:
        handles.append(Line2D([], [], color=TEXT, lw=1.5, ls="--", label="--check window"))
    ax_map.legend(handles=handles, loc="upper center", bbox_to_anchor=(0.5, -0.08),
                  ncol=3, fontsize=8, frameon=False)
    ax_map.set_title("Flight track", loc="left", fontsize=11)

    # --- table of the candidates -----------------------------------
    ax_tab = fig.add_subplot(gs_left[1])
    ax_tab.axis("off")
    rows = [f"{'':3s} {'window (UTC)':13s} {'alt':>6s} {'dtrk':>5s} {'roll':>5s} {'dalt':>5s}"
            f" {'surf':>5s} {'rain':>5s} {'echo':>5s}  {'lat, lon':s}",
            f"{'':3s} {'':13s} {'km':>6s} {'deg':>5s} {'deg':>5s} {'m':>5s}"
            f" {'':5s} {'':5s} {'pts':>5s}"]
    entries = [(f"C{k}", starts[c["index"]], vals[c["index"]]) for k, c in enumerate(cands, 1)]
    if check is not None:
        v = evaluate(sw, check, length)
        if v is not None:
            entries.append(("chk", check, v))
    for name, s, v in entries:
        rows.append(f"{name:3s} {utc(s, '%H:%M')}-{utc(s + length, '%H:%M'):7s}"
                    f" {v['alt_km']:6.2f} {v['track_change']:5.1f} {v['roll_max']:5.1f}"
                    f" {v['alt_change']:5.0f} {v['surface']:5.2f} {v['rain']:5.2f}"
                    + (f" {v['insitu_max']:5.0f}" if np.isfinite(v["insitu_max"]) else f" {'n/a':>5s}")
                    + f"  {v['lat']:.2f}, {v['lon']:.2f}")
    if not cands:
        rows.append("no window meets all criteria")
    ax_tab.text(0, 1, "\n".join(rows), transform=ax_tab.transAxes, va="top", ha="left",
                family="monospace", fontsize=9, color=TEXT)
    ax_tab.set_title("Candidates (config values: candidates.txt)", loc="left", fontsize=11)

    # --- time series -----------------------------------------------
    axes = [fig.add_subplot(gs[0, 1])]
    axes += [fig.add_subplot(gs[i, 1], sharex=axes[0]) for i in range(1, 6)]
    ax_alt, ax_hdg, ax_att, ax_echo, ax_ins, ax_cur = axes

    def bands(ax, label=False):
        for a, b in spans:
            ax.axvspan(to_dt(a), to_dt(b), color=PASS_BAND, lw=0, zorder=0)
        for k, c in enumerate(cands, 1):
            s = starts[c["index"]]
            ax.axvspan(to_dt(s), to_dt(s + length), color=CAND_BAND, lw=0, zorder=0)
            if label:
                ax.text(mdates.date2num(to_dt(s + length / 2)), 1.02, f"C{k}",
                        transform=ax.get_xaxis_transform(), ha="center", va="bottom",
                        fontsize=10, fontweight="bold", color=TEXT)
        if check is not None:
            for e in (check, check + length):
                ax.axvline(to_dt(e), color=TEXT, lw=1.0, ls="--", zorder=1)

    for ax in axes[:5]:
        bands(ax, label=ax is ax_alt)
        ax.grid(True, axis="y", color=GRID, lw=0.6)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)

    ax_alt.plot(x, sw["alt"] / 1e3, color=SERIES[0], lw=1.5, label="altitude (MSL)")
    ax_alt.plot(x, sw["agl"] / 1e3, color=SERIES[1], lw=1.5, label="above surface (AGL)")
    ax_alt.axhline(crit.min_agl, color=TEXT2, lw=0.8, ls=":")
    ax_alt.set_ylabel("height (km)")
    ax_alt.legend(handles=ax_alt.get_legend_handles_labels()[0]
                  + [Patch(color=PASS_BAND, label="meets all criteria"),
                     Patch(color=CAND_BAND, label="candidate")],
                  loc="upper right", fontsize=8, ncol=2, framealpha=0.9,
                  facecolor="white", edgecolor="none")

    for k, (name, label) in enumerate((("heading", "heading"),
                                       ("track", "track (over the ground)"))):
        a = sw[name].copy()
        a[1:][np.abs(np.diff(a)) > 180] = np.nan  # no line across 0/360
        ax_hdg.plot(x, a, color=SERIES[k], lw=1.3, label=label)
    ax_hdg.set_ylim(0, 360)
    ax_hdg.set_yticks([0, 90, 180, 270, 360])
    ax_hdg.set_ylabel("direction (deg)")
    ax_hdg.legend(loc="upper right", fontsize=8, ncol=2, framealpha=0.9,
                  facecolor="white", edgecolor="none")

    ax_att.plot(x, sw["roll"], color=SERIES[0], lw=1.2, label="roll")
    ax_att.plot(x, sw["pitch"], color=SERIES[1], lw=1.2, label="pitch")
    ax_att.set_ylim(-10, 10)
    ax_att.set_ylabel("deg (clipped at ±10)")
    ax_att.legend(loc="upper right", fontsize=8, ncol=2, framealpha=0.9,
                  facecolor="white", edgecolor="none")

    with np.errstate(invalid="ignore", divide="ignore"):
        surf = np.where(sw["n_down"] > 0, sw["n_surf"] / sw["n_down"], np.nan)
        rain = np.where(sw["n_above"] > 0, sw["n_rain"] / sw["n_above"], np.nan)
    n = 15  # about 1 min of sweeps (both radars)
    ax_echo.plot(x, running_mean(surf, n), color=SERIES[0], lw=1.5,
                 label=f"surface echo (≥ {SURF_DBZ:g} dBZ)")
    ax_echo.plot(x, running_mean(rain, n), color=SERIES[1], lw=1.5,
                 label=f"rain (≥ {RAIN_DBZ:g} dBZ above 1 km)")
    ax_echo.set_ylim(0, 1.05)
    ax_echo.set_ylabel("fraction")
    ax_echo.legend(loc="center right", fontsize=8, ncol=1, framealpha=0.9,
                   facecolor="white", edgecolor="none")

    # echo at flight level: in-situ points of cns_eldo_cai, each sweep
    known = sw["n_insitu"] >= 0
    ax_ins.scatter(x[known], sw["n_insitu"][known], s=2, color=SERIES[0], alpha=0.5, lw=0,
                   rasterized=True)
    ax_ins.axhline(crit.max_insitu, color=TEXT, lw=1.0, ls=(0, (4, 3)))
    ax_ins.text(0.005, crit.max_insitu, f" limit {crit.max_insitu:g}",
                transform=ax_ins.get_yaxis_transform(), ha="left", va="bottom", fontsize=8,
                color=TEXT, bbox={"facecolor": "white", "edgecolor": "none", "alpha": 0.85, "pad": 1})
    top = max(crit.max_insitu * 1.3, float(sw["n_insitu"].max()) * 1.05)
    ax_ins.set_ylim(0, top)
    ax_ins.set_ylabel("points / sweep")
    ax_ins.set_title("Echo at flight level: gates with echo within 5 km on near-horizontal rays"
                     " (in-situ points of cns_eldo_cai)", loc="left", fontsize=9, color=TEXT2)
    if not known.any():
        ax_ins.text(0.5, 0.5, "not known: the files have no SQI, WIDTH or VEL",
                    transform=ax_ins.transAxes, ha="center", va="center", fontsize=9, color=TEXT2)

    prof = sw["profile"].astype(float)
    hgrid = (H_BOT + (np.arange(N_H) + 0.5) * H_STEP) / 1e3
    cmap = ListedColormap(RAMP)
    cmap.set_under("lightgray")
    norm = BoundaryNorm(DBZ_LEVELS, cmap.N, extend="neither")
    order = np.argsort(t)
    pm = ax_cur.pcolormesh(x[order], hgrid, prof[order].T, cmap=cmap, norm=norm,
                           shading="nearest", rasterized=True)
    ax_cur.plot(x, sw["alt"] / 1e3, color=TEXT, lw=0.8)
    ax_cur.set_ylim(H_BOT / 1e3, min(H_TOP / 1e3, np.nanmax(sw["alt"]) / 1e3 + 4))
    ax_cur.set_ylabel("height MSL (km)")
    ax_cur.set_title("DBZ of the rays nearest nadir and zenith (black: aircraft)",
                     loc="left", fontsize=9, color=TEXT2)
    cb = fig.colorbar(pm, ax=ax_cur, location="right", pad=0.01, aspect=15)
    cb.set_label("DBZ (dBZ)")
    for s, e in ((s, s + length) for s in [starts[c["index"]] for c in cands]):
        for edge in (s, e):
            ax_cur.axvline(to_dt(edge), color=CAND_LINE, lw=1.0)
    if check is not None:
        for e in (check, check + length):
            ax_cur.axvline(to_dt(e), color=TEXT, lw=1.0, ls="--")

    ax_cur.xaxis.set_major_formatter(mdates.DateFormatter("%H:%M"))
    ax_cur.set_xlabel("time (UTC)")
    for ax in axes[:-1]:
        ax.tick_params(labelbottom=False)

    aircraft = ", ".join(str(a) for a in sw["aircraft"])
    fig.suptitle(f"{flight} ({aircraft}): candidate calibration legs "
                 f"({crit.window:g}-min windows). Look at them in HawkEye or soloiv "
                 "before choosing one" + ("; dashed: --check window" if check is not None else ""),
                 fontsize=13, color=TEXT, x=0.01, ha="left")
    fig.savefig(out_png, dpi=110)
    plt.close(fig)


# ----------------------------------------------------------------------
def parse_time(s):
    try:
        return datetime.strptime(s, "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    except ValueError:
        sys.exit(f"Error: --check takes 'YYYY-MM-DD hh:mm:ss' (UTC), not '{s}'")


def main():
    ap = argparse.ArgumentParser(
        description="Find candidate calibration legs in one TDR flight (step 0).",
        epilog="See the top of this file and docs/user_guide.md, section 4.")
    ap.add_argument("flight_dir", type=Path)
    ap.add_argument("--check", metavar="START", help="also test the window from START (UTC)")
    ap.add_argument("--out", type=Path, help="output directory (default periods/<flight>)")
    ap.add_argument("--top", type=int, default=5, help="number of candidates (5)")
    ap.add_argument("--window", type=float, default=10.0, help="window length, min (10)")
    ap.add_argument("--step", type=float, default=1.0, help="step between windows, min (1)")
    ap.add_argument("--max-track", type=float, default=5.0, help="track change, deg (5)")
    ap.add_argument("--max-roll", type=float, default=5.0, help="deg (5)")
    ap.add_argument("--max-alt-change", type=float, default=60.0, help="m (60)")
    ap.add_argument("--min-agl", type=float, default=2.0, help="km (2.0)")
    ap.add_argument("--min-surface", type=float, default=0.5, help="fraction (0.5)")
    ap.add_argument("--max-rain", type=float, default=0.3, help="fraction (0.3)")
    ap.add_argument("--max-insitu", type=float, default=500.0,
                    help="flight-level echo: in-situ points per sweep (500, what "
                         "cns_eldo_cai holds)")
    ap.add_argument("--max-gap", type=float, default=30.0, help="s (30)")
    ap.add_argument("--refresh", action="store_true", help="read the sweep files again")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) - 1),
                    help="processes for reading the files")
    crit = ap.parse_args()

    # keep the path as given (no symlinks resolved): it goes into RAW_DIRS
    flight_dir = Path(os.path.abspath(crit.flight_dir.expanduser()))
    flight = flight_dir.name
    out = (crit.out or NAV_DIR / "periods" / flight).resolve()
    out.mkdir(parents=True, exist_ok=True)
    sw = load_sweeps(flight_dir, out / "sweeps.npz", crit.refresh, crit.jobs)
    sw["tmid"] = (sw["t0"] + sw["t1"]) / 2

    starts, vals, ok, sc = scan(sw, crit)
    cands = pick_candidates(starts, ok, sc, crit)
    check = parse_time(crit.check) if crit.check else None
    length = crit.window * 60

    # sweep lists for HawkEye (remove those of an earlier run first)
    for p in out.glob("C*_*.txt"):
        if re.fullmatch(r"C\d+_(fore|aft)\.txt", p.name):
            p.unlink()
    for k, c in enumerate(cands, 1):
        s = starts[c["index"]]
        m = (sw["tmid"] >= s) & (sw["tmid"] < s + length)
        for side, name in ((0, "fore"), (1, "aft")):
            paths = sorted(sw["path"][m & (sw["side"] == side)])
            (out / f"C{k}_{name}.txt").write_text("\n".join(paths) + "\n")

    aircraft = ", ".join(str(a) for a in sw["aircraft"])
    t = sw["tmid"]
    lines = [
        f"Flight {flight} ({aircraft}), {utc(t.min())} - {utc(t.max(), '%H:%M:%S')} UTC, "
        f"{len(t)} sweeps (fore {(sw['side'] == 0).sum()}, aft {(sw['side'] == 1).sum()})",
        f"{crit.window:g}-min windows, one every {crit.step:g} min: {ok.sum()} of {len(starts)} "
        "meet all criteria:",
        f"  track change <= {crit.max_track:g} deg, |roll| <= {crit.max_roll:g} deg, "
        f"altitude change <= {crit.max_alt_change:g} m, AGL >= {crit.min_agl:g} km,",
        f"  surface echo >= {crit.min_surface:g}, rain <= {crit.max_rain:g}, "
        f"flight-level echo <= {crit.max_insitu:g} points per sweep,",
        f"  gaps <= {crit.max_gap:g} s (see the top of 0_find_period.py)",
        "",
    ]
    n_unknown = int((sw["n_insitu"] < 0).sum())
    if n_unknown:
        lines += [
            f"Warning: {n_unknown} of {len(t)} sweep files have no SQI, WIDTH or VEL, so the",
            "  flight-level echo is not tested in the windows that hold them (n/a). Convert",
            f"  the RAW files with {RADX_FIELDS} and run with --refresh",
            "  (docs/user_guide.md, section 4.1).",
            "",
        ]
    if not cands:
        lines.append("No window meets all criteria. Relax a limit (see --help), or check the data.")
    for k, c in enumerate(cands, 1):
        i = c["index"]
        s, v = starts[i], vals[i]
        a, b = c["span"]
        case = f"{flight}_{utc(s, '%H%M')}"
        lines += [
            f"C{k}  {utc(s)} - {utc(s + length, '%H:%M:%S')} UTC   score {sc[i]:.2f}",
            f"    criteria met from {utc(a, '%H:%M')} to {utc(b, '%H:%M')} "
            f"({(b - a) / 60:.0f} min); position {v['lat']:.2f}, {v['lon']:.2f}",
            *describe(v, crit),
            "    config (configs/<case>.sh):",
            *(f"        {x}" for x in config_text(flight_dir, case, s, s + length, v["lat"], v["lon"])),
            "    look at the sweeps:",
            f"        HawkEye -f $(cat {show_path(out / f'C{k}_fore.txt')})",
            f"        HawkEye -f $(cat {show_path(out / f'C{k}_aft.txt')})",
            "",
        ]
    if check is not None:
        v = evaluate(sw, check, length)
        lines.append(f"--check {utc(check)} - {utc(check + length, '%H:%M:%S')} UTC")
        if v is None:
            lines.append("    no sweeps in this window")
        else:
            bad = failed(v, crit)
            lines += [f"    {'meets all criteria' if not bad else 'fails: ' + ', '.join(LABELS[b] for b in bad)}"
                      + (f", score {score(v, crit):.2f}" if not bad else ""),
                      f"    position {v['lat']:.2f}, {v['lon']:.2f}",
                      *describe(v, crit)]
        lines.append("")
    plot(sw, crit, starts, vals, ok, cands, check, flight, out / "candidates.png")
    lines += [f"Plot: {show_path(out / 'candidates.png')}",
              "Look at the candidates in HawkEye or soloiv before choosing one "
              "(docs/user_guide.md, section 4)."]
    text = "\n".join(lines)
    (out / "candidates.txt").write_text(text + "\n")
    print(text)


if __name__ == "__main__":
    main()
