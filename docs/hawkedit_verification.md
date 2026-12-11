# Verification of the HawkEdit step

Can HawkEdit, run from the command line, replace the soloiv step (rebuilding `VR` with the cfac
of the round) without changing the result? This page records how that was checked and what came
out. Checked on December 10, 2026, on case `20241008I1_C1` (flight 20241008I1, N43RF).

> [!NOTE]
> **Where it ran.** A Linux workspace (Ubuntu 24.04, 2 cores) with the LROSE Ubuntu package of
> release `lrose-core-20261006` (the release that Homebrew installs as `core-20261006`) and
> Airborne-Radar-QC `d361f14` built with gfortran 13.3. It has **not yet been run on macOS**. Run
> `tests/check_hawkedit.sh 20241008I1_C1` once on your Mac before you rely on the HawkEdit flow
> ([below](#repeating-the-check-on-your-machine)).

## 1. The sweeps: HawkEdit against soloiv

**Input.** The 259 sweep files of the case (143 fore, 116 aft) as soloiv left them before round
10: `VR` rebuilt in soloiv with the sum of rounds 1–9 (`archive/cfac.*9_total_m`).

**HawkEdit.** The same sweeps, with `VG`, `VR`, `SW` and `NCP` left out, the same cfac written to
the `*_correction` variables by RadxConvert, and `VR`, `SW`, `NCP` rebuilt by HawkEdit
(`lib/hawkedit/navcorr_vr.js`), written back to 16-bit fields (`lib/hawkedit.sh`).

**Comparison** (`tests/compare_with_soloiv.py`), gate by gate:

| | fore | aft |
|---|---:|---:|
| `VR` gates valid in both | 4,387,426 | 3,824,230 |
| gates valid in only one of them | 0 | 0 |
| `VR` one 0.01 m/s step apart | 681 (0.016%) | 523 (0.014%) |
| `VR` the same velocity folded the other way (2 × 22.2 m/s) | 1 | 0 |
| `VR` any larger difference | 0 | 0 |
| `DBZ`, `VEL`, `WIDTH`, `SQI`, `SW`, `NCP` | identical | identical |

The 0.01 m/s steps come in whole rays: the aircraft motion that is removed is rounded to 0.01
m/s once per ray, and HawkEdit and soloiv round a few rays the other way.

**Control.** With a zero cfac instead of the cfac of rounds 1–9, only 1.7% of the `VR` gates of
the first three fore sweeps came within 0.01 m/s of soloiv. The comparison does see the cfac, and HawkEdit applies it
as soloiv does.

## 2. Round 10 through the navigation code

The sweeps of section 1 went through the rest of round 10 (`3_run_navcorr.sh` steps: RadxConvert
with the cfac of rounds 1–9, `readnetcdf_DBZ_VR`, `cns_eldo_cai` with `archive/DATA_cns_run10`).
Corrections found (as `cns_eldo_cai` writes them; every other term 0.000 in all three):

| term | Mac, soloiv (archived round 10) | Linux, soloiv sweeps | Linux, HawkEdit sweeps |
|---|---:|---:|---:|
| fore `range_delay_corr` (m) | −0.054 | −0.053 | −0.053 |
| fore `pressure_alt_corr` (m) | −0.007 | −0.007 | −0.007 |
| aft `range_delay_corr` (m) | −0.004 | −0.003 | −0.003 |
| aft `pressure_alt_corr` (m) | −0.007 | −0.007 | −0.007 |

The surface Doppler misfit agreed as well (mean 0.00334 m/s, standard deviation 1.43794 m/s in
both Linux runs). The last digit between Mac and Linux comes from the builds, not from HawkEdit.

## 3. All rounds with `run_navcorr.sh`

A copy of the case was set up from its 259 sweep files, with no rounds in `archive/` (the
HawkEdit step leaves out the `VG`, `VR`, `SW` and `NCP` that soloiv had written), and run with
`./run_navcorr.sh <case>` and its defaults. It stopped after round 5, the second round in a row
within 0.001° and 0.1 m, and suggested round 4: the round adopted by hand for this case in the
soloiv flow ([user guide, Step 5](user_guide.md#step-5-choose-the-final-cfac)).

The rounds side by side, as in the table of `4_select_cfac.sh` (largest value of fore and aft):

| round | HawkEdit: angle (°) | range delay (m) | altitude (m) | soloiv: angle (°) | range delay (m) | altitude (m) |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 0.319 | 163.974 | 103.011 | 0.319 | 163.974 | 103.010 |
| 2 | 0.009 | 6.608 | 4.469 | 0.009 | 6.608 | 4.469 |
| 3 | 0.003 | 0.661 | 0.512 | 0.003 | 0.661 | 0.513 |
| 4 | 0.000 | 0.043 | 0.090 | 0.000 | 0.043 | 0.090 |
| 5 | 0.000 | 0.053 | 0.007 | 0.000 | 0.054 | 0.007 |

After round 5 the cumulative cfac agreed with `archive/cfac.*5_total_m` of the soloiv flow to
0.001 in every term (range delay −159.176 against −159.177 m fore, −123.922 against −123.923 m
aft; altitude, tilt, rotation angle, pitch and drift identical). The spread of the surface-height
and surface-Doppler misfits (`dZsurf_sd`, `VDOPsurf_sd`) was the same in every round as in the
soloiv rounds.

A round took 4.5–6 minutes on the 2-core workspace, of which step 2 took 1–2 minutes per antenna.
The workspace restarted once during round 4; the case continued from where it stopped:
`3_run_navcorr.sh` finished round 4 from the `edit/` of that round (its `APPLIED` matched), and
`run_navcorr.sh` went on with round 5.

## HawkEdit behaviours that the scripts work around

Found with HawkEdit of `lrose-core-20261006`:

- **One file only.** From the command line, HawkEdit edits all the files only if they are in
  `YYYYMMDD/` subdirectories; otherwise it edits the first file and stops. `lib/hawkedit.sh`
  converts the sweeps into `YYYYMMDD/` first, and checks that it gets one output file per sweep.
- **`VR = VG` makes nothing.** A field copied from a field made earlier in the same script is not
  written. The script computes `VR` from `VEL` directly: `VR = REMOVE_AIRCRAFT_MOTION(VEL, 0,
  true)`.
- **32-bit floats.** HawkEdit writes every field as 32-bit floats, uncompressed (about 8 MB per
  sweep). `readnetcdf_DBZ_VR` reads only 16-bit integers and stops with `Failed to read dbz`
  (netCDF error −60). RadxConvert writes the fields back with the scale and offset that they have
  after step 1 (`params/RadxConvert_hawkedit_out.params`); `DBZ`, `VEL`, `WIDTH` and `SQI` then
  come back bit for bit. With RadxConvert's own (dynamic) 16-bit scaling instead, `DBZ` changed
  by up to 0.002 dB, and the range delay and altitude corrections of round 10 came out 0.04–0.08
  m different.
- **`SoloII = true` is needed.** Without it, `REMOVE_AIRCRAFT_MOTION` uses the track-relative
  angles that RadxConvert computes only with `apply_georeference_corrections`, a different set of
  equations (lrose-HawkEdit `navigation_correction_notes.md`). The drift-sign handling of
  `3_run_navcorr.sh` (user guide, Section 7.2) was worked out for soloiv; with `SoloII = true`,
  HawkEdit gives the same `VR` as soloiv, so it holds unchanged.
- **Message boxes.** On some errors HawkEdit shows a message box, which without a window would
  wait for ever. `lib/hawkedit.sh` stops HawkEdit after `HAWKEDIT_TIMEOUT` seconds (default
  1800).
- `HawkEdit -outdir` prints a TDRP warning ("parameter 'outdir' … not relevant"); the output
  still goes to that directory.

## Not checked

- macOS: whether the Homebrew `lrose-core` has `HawkEdit` in its `bin/`, and whether it runs with
  `QT_QPA_PLATFORM=offscreen` (if not, `HAWKEDIT_QPA=cocoa`).
- Other flights, N42RF, and calibration legs that cross 0 UTC (the files then go to two
  `YYYYMMDD/` directories, which HawkEdit should read together).
- HawkEdit's default mode (`SoloII = false`), which this workflow does not use.

## Repeating the check on your machine

On a case of the soloiv flow whose sweeps were last edited in soloiv, for example
`20241008I1_C1`:

```bash
cd ~/git/tdr_navcorr          # on the hawkedit branch
tests/check_hawkedit.sh 20241008I1_C1
```

It finds the cfac soloiv applied in that edit (from the file times), rebuilds `VR` with HawkEdit
into `cases/<case>/hawkedit_check/`, and prints the table of section 1 for fore and aft, then
`PASS` or `FAIL`. It does not change `fore/`, `aft/`, `edit/` or `archive/`; delete
`cases/<case>/hawkedit_check/` afterwards. It needs a python with numpy and netCDF4 (the
`noaa_tdr` conda environment has them).

## References

- HawkEdit command-line mode: `codebase/apps/radar/src/HawkEdit/HawkEye.cc` (`_runConsole`) and
  `PolarManager.cc` (`runScriptBatchModeConsole`) in
  [lrose-core](https://github.com/NCAR/lrose-core), tag `lrose-core-20261006`.
- `REMOVE_AIRCRAFT_MOTION` with `SoloII = true`: `SoloFunctionsModel.cc` (HawkEdit) and
  `codebase/libs/Solo/src/Solo/RemoveAcMotion.cc` (Solo library) in lrose-core.
- [lrose-HawkEdit](https://github.com/NCAR/lrose-HawkEdit): `navigation_correction_notes.md`,
  `navigation_corrections_wash_cycle.md`, meeting notes 2023.
