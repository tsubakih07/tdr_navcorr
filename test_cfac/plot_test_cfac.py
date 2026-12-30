"""Check whether the cfac was applied correctly in the test_cfac/ files.

Compares, in noaa/ and tdr_navcorr/ next to this script (or the directories given
with --dir), for fore and aft,
    original/                     converted from SIGMET, no cfac
    soloiv_only/                  cfac applied by soloiv only
    radxconvert/cfrad_corrected/  cfac applied by RadxConvert, then soloiv

Figures (written to figures/ in each directory; "radxconvert" in them is
radxconvert/cfrad_corrected/):
    corrections_<side>.png       *_correction variables: absent / value, compared
                                 with the cfac file
    angle_changes.png            which angles differ from original/, and whether
                                 altitude and range do
    angles_<side>.png            beam angles in the files
    angles_diff_<side>.png       their difference from original/, with the
                                 difference expected from the cfac
    velocity_VG_<side>.png       VEL and VG, x-z plane
    velocity_diff_VG_<side>.png  VG between the two routes, and VG compared with
                                 the values expected without and with the cfac
    ac_motion_VG_<side>.png      aircraft motion removed per ray (VG - VEL),
                                 compared with the cfac applied 0, 1 and 2 times
                                 (VR instead of VG with --field VR)
    summary.txt                  the numbers behind the figures (also printed)

original/ has no VG/VR, so "VG without cfac" is computed here from its VEL.
The expected values use the equations of soloiv (dd_radar_angles and dd_ac_vel;
Lee et al., "Mapping of the Airborne Doppler Radar Data"), which reproduce the
angles RadxConvert wrote in original/.

cfac.fore and cfac.aft are in soloiv units (altitude terms in km). soloiv
writes them as they are, so the altitude terms are in km in both routes, although
the files label them "meters".

Usage:
    ~/miniconda3/envs/noaa_tdr/bin/python plot_test_cfac.py [--field VR]
        [--dir noaa]
"""
import argparse
import re
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import netCDF4
import numpy as np
from matplotlib.colors import LinearSegmentedColormap

HERE = Path(__file__).resolve().parent
EXPERIMENTS = [HERE / "noaa", HERE / "tdr_navcorr"]
# set for each experiment in run()
BASE = OUTDIR = HERE
CFAC_NAME = ""

ORIG, SOLO, RADX = "original", "soloiv_only", "radxconvert"
DIRS = {ORIG: "original", SOLO: "soloiv_only", RADX: "radxconvert/cfrad_corrected"}
LABEL = {ORIG: "original", SOLO: "soloiv_only", RADX: "radxconvert/cfrad_corrected"}
SHORT = {ORIG: "original", SOLO: "soloiv_only", RADX: "radxconvert"}    # in the figures

# name in the cfac file -> variable in the CfRadial file
CORRECTIONS = {
    "azimuth_corr": "azimuth_correction",
    "elevation_corr": "elevation_correction",
    "range_delay_corr": "range_correction",
    "longitude_corr": "longitude_correction",
    "latitude_corr": "latitude_correction",
    "pressure_alt_corr": "pressure_altitude_correction",
    "radar_alt_corr": "altitude_correction",
    "ew_gndspd_corr": "eastward_velocity_correction",
    "ns_gndspd_corr": "northward_velocity_correction",
    "vert_vel_corr": "vertical_velocity_correction",
    "heading_corr": "heading_correction",
    "roll_corr": "roll_correction",
    "pitch_corr": "pitch_correction",
    "drift_corr": "drift_correction",
    "rot_angle_corr": "rotation_correction",
    "tilt_corr": "tilt_correction",
}
# computed from the platform angles, so a cfac changes them
BEAM_ANGLES = ["azimuth", "elevation", "track_rel_rot", "track_rel_tilt",
               "track_rel_az", "track_rel_el"]
# measured platform angles, altitude and range: expected to stay as recorded
RAW_VARS = ["heading", "roll", "pitch", "drift", "rotation", "tilt", "altitude", "range"]
METRES = ("altitude", "range")

ANGLE_TOL = 0.001     # deg
VEL_TOL = 0.0051      # m/s, half a step of the packed velocity (0.01 m/s)

# dataviz reference palette, light mode
INK, INK2, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
COLOR = {SOLO: "#257de0", RADX: "#f47230"}
GOOD, BAD, NEUTRAL, CHANGED = "#cfeed3", "#f6cccc", "#efefef", "#cce3fd"
DIVERGING = LinearSegmentedColormap.from_list(
    "blue_gray_red", ["#0e3d7e", "#257de0", "#9dc8f7", "#efefef",
                      "#f5b5b5", "#dc3c3d", "#7e1516"])
DIVERGING.set_bad("white")

# All text is 12 pt on a 6 x 6 inch figure. To make a figure larger, scale
# FIGSIZE and FONTSIZE by the same factor.
FIGSIZE, FONTSIZE = (6, 6), 12

plt.rcParams.update({
    "figure.figsize": FIGSIZE, "font.size": FONTSIZE, "axes.titlesize": FONTSIZE,
    "figure.titlesize": FONTSIZE, "text.color": INK, "axes.labelcolor": INK2,
    "axes.edgecolor": AXIS, "xtick.color": INK2, "ytick.color": INK2,
    "axes.titlelocation": "left",
    "axes.spines.top": False, "axes.spines.right": False,
    "grid.color": GRID, "grid.linewidth": 0.8, "axes.axisbelow": True,
    "figure.constrained_layout.w_pad": 0.1, "legend.frameon": False, "savefig.dpi": 300,
})


# ----------------------------------------------------------------------
# Reading
# ----------------------------------------------------------------------
def read_cfac(path):
    vals = {m[1]: float(m[2]) for m in
            re.finditer(r"^\s*(\w+)\s*=\s*(\S+)", path.read_text(), re.M)}
    missing = set(CORRECTIONS) - set(vals)
    if missing:
        raise SystemExit(f"{path}: missing {sorted(missing)}")
    return vals


def read_sweep(source, side):
    """All numeric variables of the one sweep file, NaN where missing."""
    directory = BASE / DIRS[source] / side
    files = sorted(directory.glob("cfrad.*.nc"))
    if len(files) != 1:
        raise SystemExit(f"{directory}: expected 1 cfrad.*.nc, found {len(files)}")
    out = {}
    with netCDF4.Dataset(files[0]) as nc:
        for name, var in nc.variables.items():
            if var.dtype is not str and var.dtype.kind in "fiu":
                data = np.ma.asarray(var[...]).astype(float)
                out[name] = np.ma.filled(data, np.nan)
        out["_title"] = f"{nc.instrument_name}  {nc.start_time} UTC"
    return out


# ----------------------------------------------------------------------
# Expected values
# ----------------------------------------------------------------------
def expected(sweep, cfac, times=1):
    """Beam angles (deg) and aircraft motion along the beam (m/s) with the
    cfac applied `times` times to the recorded platform angles."""
    c = {k: v * times for k, v in cfac.items()}

    def rad(var, corr):
        return np.deg2rad(sweep[var] + c[corr])

    pitch, drift = rad("pitch", "pitch_corr"), rad("drift", "drift_corr")
    track = rad("heading", "heading_corr") + drift
    rot = rad("rotation", "rot_angle_corr") + rad("roll", "roll_corr")
    tilt = rad("tilt", "tilt_corr")
    sin, cos = np.sin, np.cos
    # unit vector of the beam: x right of track, y along track, z up
    x = (cos(rot) * sin(drift) * cos(tilt) * sin(pitch)
         + cos(drift) * sin(rot) * cos(tilt) - sin(drift) * cos(pitch) * sin(tilt))
    y = (-cos(rot) * cos(drift) * cos(tilt) * sin(pitch)
         + sin(drift) * sin(rot) * cos(tilt) + cos(pitch) * cos(drift) * sin(tilt))
    z = cos(pitch) * cos(tilt) * cos(rot) + sin(pitch) * sin(tilt)
    out = {
        "azimuth": np.arctan2(x, y) + track,
        "elevation": np.arcsin(z),
        "track_rel_rot": np.arctan2(x, z),
        "track_rel_tilt": np.arcsin(y),
        "track_rel_az": np.arctan2(x, y),
        "track_rel_el": np.arcsin(z),
    }
    out = {k: np.rad2deg(v) for k, v in out.items()}
    ground_speed = np.hypot(sweep["eastward_velocity"],
                            sweep["northward_velocity"]) + c["ew_gndspd_corr"]
    out["ac_vel"] = ground_speed * y + sweep["vertical_velocity"] * z
    return out


def wrap(value, half):
    """Fold into [-half, half)."""
    return (value + half) % (2 * half) - half


def angle_diff(a, b):
    return wrap(a - b, 180.0)


def maxabs(a):
    return float(np.nanmax(np.abs(a)))


def beam_vector(sweep):
    az, el = np.deg2rad(sweep["azimuth"]), np.deg2rad(sweep["elevation"])
    return np.stack([np.sin(az) * np.cos(el), np.cos(az) * np.cos(el), np.sin(el)])


# ----------------------------------------------------------------------
# Figures
# ----------------------------------------------------------------------
def save(fig, name):
    path = OUTDIR / name
    fig.savefig(path, facecolor="white")
    plt.close(fig)
    print(f"wrote {path}")


def heading(fig, text, sweep=None):
    text += "\n"
    if sweep is not None:
        text += re.sub(r"\.\d+ UTC", " UTC", sweep["_title"]) + ", "
    text += f"cfac: {CFAC_NAME}"
    fig.suptitle(text, x=0.01, ha="left")


def draw_table(ax, rows, columns, widths, cells):
    """cells[i][j] = (text, fill color); widths are relative."""
    left = np.concatenate([[0], np.cumsum(widths)])
    for i, row in enumerate(cells):
        for j, (text, fill) in enumerate(row):
            ax.add_patch(plt.Rectangle((left[j] + 0.02, i + 0.06), widths[j] - 0.04, 0.88,
                                       facecolor=fill, linewidth=0))
            ax.text(left[j] + widths[j] / 2, i + 0.5, text, ha="center",
                    va="center_baseline")
    ax.set_xlim(0, left[-1])
    ax.set_ylim(len(rows), 0)
    ax.set_xticks(left[:-1] + np.array(widths) / 2, columns)
    ax.set_yticks(np.arange(len(rows)) + 0.5, rows)
    ax.xaxis.tick_top()
    ax.tick_params(length=0)
    ax.spines[:].set_visible(False)


def plot_corrections(side, sweeps, cfac):
    cells = []
    for key, var in CORRECTIONS.items():
        row = [(f"{cfac[key]:g}", "white")]
        for src in DIRS:
            if var not in sweeps[src]:
                row.append(("absent", NEUTRAL))
                continue
            value = float(sweeps[src][var])
            same = np.isclose(value, cfac[key], atol=1e-5)
            row.append((f"{value:g} {'✓' if same else '✗'}", GOOD if same else BAD))
        cells.append(row)
    fig, ax = plt.subplots(layout="constrained")
    draw_table(ax, [v.removesuffix("_correction") for v in CORRECTIONS.values()],
               ["cfac file"] + [SHORT[s] for s in DIRS], [0.95, 0.9, 1.1, 1.1], cells)
    heading(fig, f"*_correction, {side} (✓ same as the cfac file, ✗ different)")
    save(fig, f"corrections_{side}.png")


def plot_angle_changes(data):
    names = BEAM_ANGLES + RAW_VARS
    cells = [[] for _ in names]
    for sweeps in data.values():
        for src in (SOLO, RADX):
            for row, var in zip(cells, names):
                diff = sweeps[src][var] - sweeps[ORIG][var]
                diff = maxabs(diff if var in METRES else wrap(diff, 180.0))
                unit = " m" if var in METRES else "°"
                row.append(("same", NEUTRAL) if diff == 0 else
                           (f"{diff:.3f}{unit}", CHANGED))
    fig, ax = plt.subplots(layout="constrained")
    draw_table(ax, names, [f"{side}\n{SHORT[s]}" for side in data for s in (SOLO, RADX)],
               [1, 1, 1, 1], cells)
    heading(fig, "Max |difference| from original")
    save(fig, "angle_changes.png")


def plot_angles(side, sweeps, exp0, exp1):
    names = ["azimuth", "elevation", "track_rel_rot", "track_rel_tilt"]
    order = np.argsort(sweeps[ORIG]["rotation"])
    rot = sweeps[ORIG]["rotation"][order]

    def four_panels(draw, title, name):
        fig, axes = plt.subplots(2, 2, sharex=True, layout="constrained")
        for ax, var in zip(axes.flat, names):
            draw(ax, var)
            ax.set_title(var)
            ax.grid(True)
            ax.set_xlim(0, 360)
            ax.set_xticks(range(0, 361, 90))
        for ax in axes[:, 0]:
            ax.set_ylabel("deg")
        for ax in axes[1]:
            ax.set_xlabel("rotation in the file (deg)")
        fig.legend(*axes[0, 0].get_legend_handles_labels(), loc="outside lower center",
                   ncols=3, markerscale=1.5, columnspacing=1.5)
        heading(fig, title, sweeps[ORIG])
        save(fig, name)

    def values(ax, var):
        for src, color, size in ((ORIG, INK2, 7), (SOLO, COLOR[SOLO], 4.5),
                                 (RADX, COLOR[RADX], 2)):
            ax.plot(rot, sweeps[src][var][order], ".", color=color, ms=size,
                    label=SHORT[src])

    def differences(ax, var):
        for src in (SOLO, RADX):
            ax.plot(rot, angle_diff(sweeps[src][var], sweeps[ORIG][var])[order],
                    color=COLOR[src], lw=2, label=SHORT[src])
        ax.plot(rot, angle_diff(exp1[var], exp0[var])[order], color=INK, lw=1.2,
                ls=(0, (4, 4)), label="expected")

    four_panels(values, f"Beam angles in the files, {side}", f"angles_{side}.png")
    four_panels(differences, f"Beam angles: difference from original, {side}",
                f"angles_diff_{side}.png")


def xz_edges(sweep):
    """Corners (km) of the gates in the plane across the track, from the
    angles and range stored in the file. z is height above sea level."""
    rot, tilt = np.deg2rad(sweep["track_rel_rot"]), np.deg2rad(sweep["track_rel_tilt"])
    ux, uz = np.sin(rot) * np.cos(tilt), np.sin(np.deg2rad(sweep["elevation"]))

    def edges(v):
        mid = 0.5 * (v[1:] + v[:-1])
        return np.concatenate([[2 * v[0] - mid[0]], mid, [2 * v[-1] - mid[-1]]])

    r = edges(sweep["range"] / 1000.0)
    alt = edges(sweep["altitude"] / 1000.0)
    return np.outer(edges(ux), r), alt[:, None] + np.outer(edges(uz), r)


def plot_velocity(side, sweeps, exp0, exp1, field, nyquist, zmax):
    vel = sweeps[ORIG]["VEL"]
    solo, radx = sweeps[SOLO][field], sweeps[RADX][field]
    between = solo - radx
    effect = wrap(radx - vel - exp0["ac_vel"][:, None], nyquist)
    residual = wrap(radx - vel - exp1["ac_vel"][:, None], nyquist)
    lim = max(0.1, np.ceil(10 * maxabs(effect)) / 10)
    rmax = sweeps[ORIG]["range"].max() / 1000.0

    def three_panels(panels, vmax, title, name):
        fig, axes = plt.subplots(3, 1, sharex=True, sharey=True, layout="constrained")
        for ax, (geom, values, label) in zip(axes, panels):
            x, z = xz_edges(geom)
            mesh = ax.pcolormesh(x, z, np.ma.masked_invalid(values), cmap=DIVERGING,
                                 vmin=-vmax, vmax=vmax, rasterized=True)
            ax.axhline(0, color=INK2, lw=0.8)
            ax.set_title(label)
        fig.colorbar(mesh, ax=axes, label="m/s", pad=0.02, aspect=35)
        axes[0].set(xlim=(-rmax, rmax), ylim=(-1, zmax))
        axes[1].set_ylabel("height (km)")
        axes[2].set_xlabel("distance right of track (km)")
        heading(fig, title, sweeps[ORIG])
        save(fig, name)

    three_panels([(sweeps[ORIG], vel, "original: VEL (motion not removed)"),
                  (sweeps[SOLO], solo, f"soloiv_only: {field}"),
                  (sweeps[RADX], radx, f"radxconvert: {field}")],
                 nyquist, f"{field}, {side} (folded at ±{nyquist:g} m/s)",
                 f"velocity_{field}_{side}.png")
    three_panels([(sweeps[RADX], values, f"{label}: max {maxabs(values):.3f} m/s")
                  for values, label in ((between, "soloiv_only − radxconvert"),
                                        (effect, f"{field} − expected without cfac"),
                                        (residual, f"{field} − expected with cfac"))],
                 lim, f"Differences in {field}, {side}",
                 f"velocity_diff_{field}_{side}.png")


def removed_motion(sweep, field, exp, nyquist):
    """Per ray: (field - VEL) minus the expected aircraft motion, m/s."""
    diff = wrap(sweep[field] - sweep["VEL"] - exp["ac_vel"][:, None], nyquist)
    return np.array([np.median(r[np.isfinite(r)]) if np.isfinite(r).any() else np.nan
                     for r in diff])


def plot_ac_motion(side, sweeps, exp0, exp1, exp2, field, nyquist):
    order = np.argsort(sweeps[ORIG]["rotation"])
    rot = sweeps[ORIG]["rotation"][order]
    fig, (top, bottom) = plt.subplots(2, 1, sharex=True, layout="constrained")
    top.axhline(0, color=INK2, lw=1.5, ls=(0, (1, 2)), label="expected, no cfac")
    top.plot(rot, (exp1["ac_vel"] - exp0["ac_vel"])[order], color=INK, lw=1.2,
             ls=(0, (4, 4)), zorder=5, label="expected, cfac once")
    top.plot(rot, (exp2["ac_vel"] - exp0["ac_vel"])[order], color=INK2, lw=1.5,
             label="expected, cfac twice")
    for src, size in ((SOLO, 7), (RADX, 3)):
        top.plot(rot, removed_motion(sweeps[src], field, exp0, nyquist)[order], ".",
                 color=COLOR[src], ms=size, label=SHORT[src])
        bottom.plot(rot, removed_motion(sweeps[src], field, exp1, nyquist)[order], ".",
                    color=COLOR[src], ms=size, label=SHORT[src])
    top.set_title(f"{field} − VEL − motion expected without cfac")
    bottom.set_title(f"{field} − VEL − motion expected with cfac (once)")
    for sign in (-1, 1):
        bottom.axhline(sign * 0.005, color=INK2, lw=1.5, ls=(0, (6, 4)),
                       label="rounding, ±0.005 m/s" if sign > 0 else None)
    bottom.set_ylim(-0.012, 0.012)
    if maxabs(removed_motion(sweeps[SOLO], field, exp1, nyquist)) > 0.012 or \
            maxabs(removed_motion(sweeps[RADX], field, exp1, nyquist)) > 0.012:
        bottom.autoscale(axis="y")
    for ax in (top, bottom):
        ax.grid(True)
        ax.set_ylabel("m/s")
    bottom.set_xlim(0, 360)
    bottom.set_xticks(range(0, 361, 60))
    entries = {label: handle for ax in (top, bottom)
               for handle, label in zip(*ax.get_legend_handles_labels())}
    fig.legend(entries.values(), entries.keys(), loc="outside lower center", ncols=2)
    bottom.set_xlabel("rotation angle in the file (deg)")
    heading(fig, f"Aircraft motion removed from {field}, {side}", sweeps[ORIG])
    save(fig, f"ac_motion_{field}_{side}.png")


# ----------------------------------------------------------------------
# Numbers
# ----------------------------------------------------------------------
def summarize(side, sweeps, cfac, exps, field, nyquist):
    exp0, exp1, _ = exps
    nonzero = ", ".join(f"{k} {v:g}" for k, v in cfac.items() if v)
    lines = [f"=== {side}: {sweeps[ORIG]['_title']}", f"cfac (nonzero terms): {nonzero}",
             "check of the equations: original vs. computed without cfac, max "
             f"{max(maxabs(angle_diff(sweeps[ORIG][v], exp0[v])) for v in BEAM_ANGLES):.5f} deg"]
    for src in DIRS:
        s = sweeps[src]
        lines.append(f"[{LABEL[src]}]")
        present = [v for v in CORRECTIONS.values() if v in s]
        wrong = [v for k, v in CORRECTIONS.items()
                 if v in s and not np.isclose(float(s[v]), cfac[k], atol=1e-5)]
        lines.append(f"  *_correction   {len(present)} of {len(CORRECTIONS)} present"
                     + (f"; differ from the cfac file: {', '.join(wrong) or 'none'}"
                        if present else ""))

        err0 = max(maxabs(angle_diff(s[v], exp0[v])) for v in BEAM_ANGLES)
        err1 = max(maxabs(angle_diff(s[v], exp1[v])) for v in BEAM_ANGLES)
        state = ("cfac APPLIED" if err1 < ANGLE_TOL else
                 "cfac NOT applied" if err0 < ANGLE_TOL else "UNEXPECTED")
        lines.append(f"  beam angles    {state} (max error with cfac {err1:.4f} deg, "
                     f"without {err0:.4f} deg)")
        raw = [v for v in RAW_VARS if maxabs(s[v] - sweeps[ORIG][v]) > 0]
        lines.append(f"  platform angles, altitude, range: {'changed: ' + ', '.join(raw) if raw else 'as in original'}")
        lines.append(f"  range          first gate {s['range'][0]:g} m"
                     f" (range_delay_corr {cfac['range_delay_corr']:g} m)")
        for f in ("VG", "VR"):
            if f not in s:
                lines.append(f"  {f}             absent")
                continue
            errs = [maxabs(wrap(s[f] - s["VEL"] - e["ac_vel"][:, None], nyquist))
                    for e in exps]
            names = ["cfac NOT applied", "cfac APPLIED once", "cfac applied TWICE"]
            best = int(np.argmin(errs))
            state = names[best] if errs[best] < VEL_TOL else "UNEXPECTED"
            lines.append(f"  {f}             {state} (max error, cfac applied 0/1/2 times: "
                         + "/".join(f"{e:.3f}" for e in errs) + " m/s)")
    solo, radx = sweeps[SOLO], sweeps[RADX]
    same_mask = np.array_equal(np.isnan(solo[field]), np.isnan(radx[field]))
    lines.append(f"{field} soloiv_only vs. radxconvert: max |difference| "
                 f"{maxabs(solo[field] - radx[field]):g} m/s, missing gates "
                 f"{'the same' if same_mask else 'DIFFERENT'}")
    cosang = np.clip((beam_vector(solo) * beam_vector(radx)).sum(axis=0), -1, 1)
    shift = np.arccos(cosang).max()
    lines.append(f"beam direction soloiv_only vs. radxconvert (azimuth/elevation in the file): "
                 f"max {np.rad2deg(shift):.3f} deg = {shift * solo['range'].max():.0f} m "
                 f"at {solo['range'].max() / 1000:g} km")
    return lines


def run(directory, args):
    global BASE, OUTDIR, CFAC_NAME
    BASE = directory.resolve()
    OUTDIR = BASE / "figures"
    CFAC_NAME = args.cfac_name or BASE.name
    if not (BASE / DIRS[ORIG]).is_dir():
        raise SystemExit(f"{BASE}: no {DIRS[ORIG]}/ there")
    OUTDIR.mkdir(exist_ok=True)

    data, cfacs, report = {}, {}, []
    for side in ("fore", "aft"):
        data[side] = {src: read_sweep(src, side) for src in DIRS}
        cfacs[side] = read_cfac(BASE / DIRS[SOLO] / side / f"cfac.{side}")
        other = read_cfac(BASE / DIRS[RADX] / side / f"cfac.{side}")
        if other != cfacs[side]:
            raise SystemExit(f"{side}: soloiv_only and radxconvert used different cfac files")

    plot_angle_changes(data)
    for side, sweeps in data.items():
        plot_corrections(side, sweeps, cfacs[side])
        nyquist = float(sweeps[ORIG]["nyquist_velocity"][0])
        exps = [expected(sweeps[ORIG], cfacs[side], times=n) for n in (0, 1, 2)]
        plot_angles(side, sweeps, exps[0], exps[1])
        plot_velocity(side, sweeps, exps[0], exps[1], args.field, nyquist, args.zmax)
        plot_ac_motion(side, sweeps, *exps, args.field, nyquist)
        report += summarize(side, sweeps, cfacs[side], exps, args.field, nyquist) + [""]

    text = "\n".join(report)
    (OUTDIR / "summary.txt").write_text(text)
    print("\n" + text)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--field", default="VG", choices=["VG", "VR"],
                        help="velocity field to plot (default VG)")
    parser.add_argument("--zmax", type=float, default=18.0,
                        help="top of the velocity plots, km (default 18)")
    parser.add_argument("--dir", type=Path, nargs="+", default=EXPERIMENTS,
                        help="directories with original/, soloiv_only/ and radxconvert/ "
                             "(default: noaa and tdr_navcorr next to this script)")
    parser.add_argument("--cfac-name", help="name of the cfac in the figures "
                        "(default: the name of the directory)")
    args = parser.parse_args()
    for directory in args.dir:
        run(directory, args)


if __name__ == "__main__":
    main()
