#!/usr/bin/env python3
"""Compare sweep files whose VR was rebuilt by HawkEdit with the same sweeps
edited in soloiv.

Usage: compare_with_soloiv.py <soloiv_dir> <hawkedit_dir> [--tol 0.011]

For every sweep file (cfrad.*.nc) in both directories, compares the fields
that readnetcdf_DBZ_VR reads (DBZ, VR, SW, NCP) and the fields they come
from (VEL, WIDTH, SQI). For each field it prints the gates valid in both,
the gates valid in only one of them, the largest difference, and how many
gates differ by more than the tolerance. Two velocities that differ by
twice the Nyquist velocity (the same velocity, folded the other way) count
as equal; their number is printed. The default tolerance, 0.011, is one
step of the 16-bit encoding (0.01 m/s) plus rounding.

Exit status 0 if every field passes (same valid gates, no difference over
the tolerance), 1 otherwise. Needs numpy and netCDF4.
"""
import argparse
import glob
import os
import sys

import numpy as np
from netCDF4 import Dataset

FIELDS = ["VR", "SW", "NCP", "DBZ", "VEL", "WIDTH", "SQI"]
VELOCITIES = {"VR", "VEL"}


def read(nc, name):
    if name not in nc.variables:
        return None
    v = nc.variables[name]
    v.set_auto_maskandscale(True)
    x = np.ma.masked_invalid(np.ma.array(v[:], dtype=float))
    return np.asarray(x.filled(np.nan)), np.ma.getmaskarray(x)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("soloiv_dir")
    ap.add_argument("hawkedit_dir")
    ap.add_argument("--tol", type=float, default=0.011)
    a = ap.parse_args()

    def names(d):
        return {os.path.basename(p) for p in glob.glob(os.path.join(d, "cfrad.*.nc"))}

    s_names, h_names = names(a.soloiv_dir), names(a.hawkedit_dir)
    common = sorted(s_names & h_names)
    if not common:
        print("No sweep files in common.")
        return 1
    if s_names != h_names:
        print(f"Warning: {len(s_names - h_names)} files only in {a.soloiv_dir}, "
              f"{len(h_names - s_names)} only in {a.hawkedit_dir}")

    tot = {f: dict(both=0, only_s=0, only_h=0, over=0, folded=0, step=0, maxd=0.0, missing=0)
           for f in FIELDS}
    for n in common:
        with Dataset(os.path.join(a.soloiv_dir, n)) as s, Dataset(os.path.join(a.hawkedit_dir, n)) as h:
            nyq = None
            if "nyquist_velocity" in s.variables:
                nyq = np.asarray(s.variables["nyquist_velocity"][:], dtype=float)
            for f in FIELDS:
                t = tot[f]
                xs, xh = read(s, f), read(h, f)
                if xs is None or xh is None or xs[0].shape != xh[0].shape:
                    t["missing"] += 1
                    continue
                (x, mx), (y, my) = xs, xh
                both = ~mx & ~my
                t["both"] += int(both.sum())
                t["only_s"] += int((~mx & my).sum())
                t["only_h"] += int((mx & ~my).sum())
                d = np.abs(x - y)
                if f in VELOCITIES and nyq is not None and nyq.shape[0] == d.shape[0]:
                    d_fold = np.abs(d - 2.0 * nyq[:, None])
                    folded = both & (d > a.tol) & (d_fold <= a.tol)
                    t["folded"] += int(folded.sum())
                    d = np.where(folded, d_fold, d)
                d = np.where(both, d, 0.0)
                t["over"] += int((d > a.tol).sum())
                t["step"] += int(((d > 0.005) & (d <= a.tol)).sum())
                t["maxd"] = max(t["maxd"], float(d.max()) if d.size else 0.0)

    ok = True
    print(f"{len(common)} sweep files compared, tolerance {a.tol}")
    print(f"  {'field':6s} {'valid in both':>13s} {'only soloiv':>11s} {'only HawkEdit':>13s}"
          f" {'max |d|':>8s} {'one 0.01 step':>13s} {'folded':>6s} {'over tol':>8s}")
    for f in FIELDS:
        t = tot[f]
        passed = t["missing"] == 0 and t["only_s"] == 0 and t["only_h"] == 0 and t["over"] == 0
        ok &= passed
        miss = f"  (missing in {t['missing']} files)" if t["missing"] else ""
        print(f"  {f:6s} {t['both']:13d} {t['only_s']:11d} {t['only_h']:13d} {t['maxd']:8.4f}"
              f" {t['step']:13d} {t['folded']:6d} {t['over']:8d}  {'PASS' if passed else 'FAIL'}{miss}")
    print("RESULT:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
