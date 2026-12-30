# test_cfac: what a cfac changes in the sweep files

Last updated December 29, 2026.

This directory answers two questions with data of flight 20241008I1 (N43RF, Hurricane Milton):

1. When a cfac is applied by soloiv, or by RadxConvert and then soloiv, what changes in the
   CfRadial files, and is the cfac applied correctly?
   ([Section 3](#3-is-the-cfac-applied-correctly))
2. Which cfac gives the better velocities at the surface: the one from NOAA or the one found by
   tdr_navcorr? ([Section 4](#4-which-cfac-is-better-at-the-surface))

**In short:** both routes apply the cfac exactly once to `VG` and `VR`. Only RadxConvert also
corrects the beam angles in the file, and neither changes `range` or `altitude`. At the surface,
the NOAA cfac gives the better velocities over land and on the low sea legs; the tdr_navcorr
cfac gives the better surface height of the two.

## 1. Layout

```text
test_cfac/
├── noaa/                    # experiment with the NOAA cfac
│   ├── original/            #   sweeps without cfac
│   ├── soloiv_only/         #   cfac applied by soloiv
│   ├── radxconvert/         #   input sweeps and parameter files for RadxConvert
│   │   └── cfrad_corrected/ #   cfac applied by RadxConvert, then by soloiv
│   └── figures/             #   output of plot_test_cfac.py
├── tdr_navcorr/             # the same experiment with the cfac found by tdr_navcorr
├── plot_test_cfac.py        # figures and numbers for question 1
├── compare_surface_vg.py    # figures and numbers for question 2
└── surface_vg/              # output of compare_surface_vg.py
```

`original/`, `soloiv_only/`, `radxconvert/` and `cfrad_corrected/` each have a `fore/` and an
`aft/` directory with one sweep. **Git does not track these**, so a fresh clone holds only the
scripts, the parameter files, the figures and the numbers. [Section 2](#2-how-the-files-were-made)
tells how to make the sweeps again.

## 2. How the files were made

### Sweeps

One fore and one aft sweep at 10:02 UTC on October 8, 2024, the same in both experiments:

| Antenna | Sigmet RAW file | Start (UTC) |
|---|---|---|
| fore (`N43RF-TM`) | `3TM241008100200.RAW8LAM` | 10:02:00 |
| aft (`N43RF-TS`) | `3TS241008100201.RAW8SMZ` | 10:02:01 |

They were converted with

```bash
RadxConvert -const_ngates -sort_rays_by_time -apply_georefs -primary_axis y_prime -radar_num 2 <raw file>
```

and copied to `original/`, `soloiv_only/` and `radxconvert/`. The aircraft was turning at that
time (roll 10°).

### cfac files

| Experiment | cfac | For soloiv | For RadxConvert |
|---|---|---|---|
| `noaa/` | `cfac_43` from NOAA | `data/navcorr/noaa/2024/cfac_43.*` | the same files |
| `tdr_navcorr/` | final cfac of calibration leg `20241008I1_C1` (08:34–08:44 UTC) | `cases/20241008I1_C1/archive/selected/cfac.*` | `cases/20241008I1_C1/archive/cfac.*3_total_m` |

The altitude terms must be in **km for soloiv** and in **m for RadxConvert**, hence the two
versions of the tdr_navcorr cfac. In `cfac_43` they are zero.

| Term | NOAA fore | NOAA aft | tdr_navcorr fore | tdr_navcorr aft |
|---|---|---|---|---|
| `range_delay_corr` (m) | -250 | -240 | -159.166 | -123.909 |
| `pressure_alt_corr` (m) | 0 | 0 | -99.054 | -99.054 |
| `pitch_corr` (deg) | 0.130 | 0.130 | -0.057 | -0.057 |
| `drift_corr` (deg) | 0.170 | 0.170 | 0.198 | 0.198 |
| `rot_angle_corr` (deg) | 0.040 | 0.010 | 0.149 | 0.088 |
| `tilt_corr` (deg) | 0.060 | -0.140 | 0.030 | 0.325 |

### RadxConvert

For fore, and in the same way for aft (use `tdr_navcorr` in place of `noaa` for the other
experiment):

```bash
cd ~/git/tdr_navcorr/test_cfac/noaa/radxconvert
RadxConvert -params RadxConvert.fore.params \
  -apply_georefs -primary_axis y_prime \
  -outdir cfrad_corrected/fore -f fore/*.nc
mv cfrad_corrected/fore/20241008/*.nc cfrad_corrected/fore/
```

`georeference_corrections_path` in the parameter file names the cfac with its full path; change
it if the repository is not in the same place.

### soloiv

For `soloiv_only/` and `radxconvert/cfrad_corrected/`, fore and aft, with
[`apply_cfac_all.sh`](../docs/apply_cfac_all.md):

```bash
cd ~/git/tdr_navcorr
./apply_cfac_all.sh test_cfac/noaa/soloiv_only/fore data/navcorr/noaa/2024/cfac_43.fore
```

Then run the five Editor commands that the script prints. soloiv was built from commit `941452e`;
versions before `c14bcbb` do not store the cfac in the file.

- `noaa/` was edited by hand.
- `tdr_navcorr/` was edited by a small program that calls the Editor code of soloiv. For `noaa/`
  the same program gave files identical to those edited by hand, except for the creation time of
  the RadxConvert output.
- Each edited directory has a `cfac_applied.log`. The paths in it are those from before
  `test_cfac/` was moved to its present place.

## 3. Is the cfac applied correctly?

Yes. The results are the same for both cfacs:

| In the file | soloiv only | RadxConvert, then soloiv |
|---|---|---|
| `VG`, `VR` | cfac applied once | cfac applied once, same values as soloiv only |
| `azimuth`, `elevation`, `track_rel_*` | **not corrected** | corrected |
| `*_correction` | the 16 terms of the cfac | the 16 terms of the cfac |
| `rotation`, `tilt`, `roll`, `pitch`, `heading`, `drift` | as measured | as measured |
| `range`, `altitude` | **not corrected** | **not corrected** |

`VG` and `VR` agree with the values expected from the equations of soloiv within 0.005 m/s, the
rounding in the file. Applying the cfac twice or not at all would give errors of up to
0.5–1.0 m/s.

What this means for the use of the files:

- **Positions.** With soloiv only, `azimuth` and `elevation` in the file lack the cfac. For these
  two sweeps the beam is off by up to 0.39° (370 m at 54 km). Run RadxConvert as well if the next
  program reads these angles.
- **Range delay and altitude.** They are only recorded in `range_correction` and
  `pressure_altitude_correction`. The next program has to apply them.
- **Order.** soloiv stores the altitude terms in km, although the variable is labelled `meters`.
  In `cfrad_corrected/` it replaced the -99.054 m from RadxConvert by -0.099054. With **soloiv
  first and RadxConvert second**, `VG`, `VR` and the angles are the same and the altitude term
  stays in m. This order is the better one for real processing.

Details: `noaa/figures/summary.txt` and `tdr_navcorr/figures/summary.txt`.

## 4. Which cfac is better at the surface?

The surface hardly moves, so `VG` at the surface echo should be close to 0 after the correction.
`compare_surface_vg.py` applies each cfac to the same surface gates of the whole flight. Mean `VG`
in m/s, fore / aft:

| Part of the flight | No cfac | NOAA | tdr_navcorr |
|---|---|---|---|
| 10:02 sweeps (149 rays) | -1.30 / +0.71 | -0.96 / +0.67 | -1.35 / +1.23 |
| **Land (Florida)** | -0.32 / +0.20 | **+0.07 / +0.13** | -0.38 / +0.79 |
| Calibration leg C1 | +0.13 / -0.78 | +0.60 / -0.83 | **+0.09 / -0.08** |
| 7 km legs after C1 | +0.34 / -0.97 | +0.80 / -1.02 | **+0.27 / -0.27** |
| Low sea legs (09:40–13:35) | -0.52 / -0.01 | **-0.14 / -0.05** | -0.56 / +0.57 |

- **Velocity: NOAA is better.** Land is the strictest test, because it does not move at all. On
  the low sea legs the rms of the 5-min means is 0.51 m/s for NOAA, 0.62 without cfac and 0.75
  for tdr_navcorr.
- **The tdr_navcorr cfac fits its own calibration leg, but probably not the antenna.**
  `cns_eldo_cai` assumes that the surface is at rest. On a single heading, a sea surface that
  moves along the track looks like opposite tilt errors of fore and aft. The land data suggest
  that its aft tilt is about 0.4° too large. When the aircraft leaves the coast on the same
  heading, (fore − aft)/2 jumps by about 0.3 m/s (`surface_vg/coast_vg.png`), which an antenna
  angle cannot do.
- **Height: tdr_navcorr is better than NOAA.** Over the sea, the surface echo is 200–230 m too
  high with the NOAA cfac and between -12 and +42 m with tdr_navcorr. Without cfac it is between
  -25 and +4 m.

So the cfac of leg C1 should not be taken as final for velocities. Calibrating over land, or on
legs with different headings, should separate the tilt from the motion of the sea surface; this
has not been tried yet.

Details: `surface_vg/summary.txt`. Start with the figure `surface_vg/segments_vg.png`.

## 5. Making the figures again

Python needs numpy, netCDF4 and matplotlib; `compare_surface_vg.py` also needs cartopy and
shapely.

```bash
cd ~/git/tdr_navcorr/test_cfac

# question 1: both experiments, or one with --dir
python plot_test_cfac.py
python plot_test_cfac.py --dir noaa --field VR

# question 2: NOAA and tdr_navcorr, or other cfacs (up to 3, altitude in km)
python compare_surface_vg.py
python compare_surface_vg.py --cfac NOAA ../data/navcorr/noaa/2024/cfac_43.fore ../data/navcorr/noaa/2024/cfac_43.aft \
    --cfac new <fore file> <aft file> --out <directory>
```

`plot_test_cfac.py` needs the sweeps of [Section 2](#2-how-the-files-were-made).
`compare_surface_vg.py` needs all sweeps of the flight in
`data/raw/TDR/Milton/20241008I1/cfrad/TM` and `TS`, converted as in Section 2. It reads them once
(about 30 s) and saves the surface echoes in `surface_vg/surface_echo.npz` (42 MB, not tracked by
git). The options and the figures are described at the top of each script.
