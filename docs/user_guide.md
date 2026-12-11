# tdr_navcorr User Guide

Navigation and pointing corrections (cfac) for the NOAA P-3 Tail Doppler Radar.
Applies to tdr_navcorr with case directories (`cases/<case>/`, December 8, 2026) and later. Last
updated December 10, 2026. This is the guide of branch `hawkedit`, where HawkEdit rebuilds the
Doppler velocity between rounds; the guide of the soloiv flow is on branch `main`.

> [!NOTE]
> **Status.** The workflow has been tested on calibration legs of one flight so far,
> 20241008I1 (N43RF, Hurricane Milton): candidate C1, 08:34–08:44 UTC (case `20241008I1_C1`),
> which is the example in this guide, and 09:18–09:28 UTC (case `20241008I1_test`). A calibration
> leg at 3.1 km, 09:39–09:49 UTC (case `20241008I1_C3`), did not converge because of echo at
> flight level ([why the choice of calibration leg matters](why_period_matters.md)). The sign
> change of `drift_corr` ([Section 7.2](#72-sign-of-the-drift-correction)) has not yet been
> checked on N42RF or on other flights.
>
> **HawkEdit step.** Checked against soloiv on case `20241008I1_C1` in a Linux workspace with
> LROSE 20261006: the same `VR` to within one 0.01 m/s step, and the same corrections
> ([verification](hawkedit_verification.md)). Not yet run on macOS: run
> `tests/check_hawkedit.sh 20241008I1_C1` once before you rely on it
> ([Section 3.2](#32-check)).

tdr_navcorr finds the navigation and pointing corrections (cfac files) for the fore and aft
antennas of the NOAA P-3 Tail Doppler Radar (TDR) from a *calibration leg*: a short stretch,
about 10 minutes, of straight-and-level flight on one leg of the flight. The scripts wrap the
navigation code of [Airborne-Radar-QC](https://github.com/mmbell/Airborne-Radar-QC) and keep
track of the rounds, the sums and the units. Between rounds, HawkEdit (LROSE) rebuilds the Doppler
velocity from the command line, so `run_navcorr.sh` runs all the rounds of a calibration leg in
one command. Choosing the calibration leg and the final cfac is left to you.

This guide walks through one calibration leg from start to finish, then explains the files,
the default settings and the common errors. The [design notes](design_notes.md) explain why the
scripts work the way they do.

## Contents

1. [How it works](#1-how-it-works)
2. [Quick start](#2-quick-start)
3. [One-time setup](#3-one-time-setup)
4. [Choose a calibration leg](#4-choose-a-calibration-leg)
5. [Step by step](#5-step-by-step)
6. [Files and units](#6-files-and-units)
7. [Things to know](#7-things-to-know)
8. [Default settings (DATA_cns_run)](#8-default-settings-data_cns_run)
9. [Troubleshooting](#9-troubleshooting)
10. [Known issues and open questions](#10-known-issues-and-open-questions)
11. [References](#11-references)

## 1. How it works

The method uses the echo from the Earth's surface, whose height and velocity are known: in the
default settings the surface lies at a constant 0 km and does not move. During the calibration
leg, `cns_eldo_cai` (Airborne-Radar-QC, based on Georgis et al. 2000)
compares the surface height seen by the radar with that level, and the surface Doppler velocity
with zero. From the misfits it solves for the errors in tilt, rotation angle, pitch, heading,
range delay and aircraft altitude. Tilt, rotation angle and range delay are solved separately
for the fore and aft antennas.

The correction is iterative. Each round finds the errors that remain with the cfac applied
before it (by HawkEdit, when it rebuilds the Doppler velocity), and the cfac for the next round is
the sum of all rounds so far. You repeat
rounds until the corrections are close to zero, then adopt the cfac that tested best.

Each calibration leg is a *case*, named by `CASE` in its config. A case has its own working
directory, `cases/<case>/`, and every script after Step 1 takes the case name as its first
argument, so several calibration legs (for example on the outbound and inbound legs of a flight)
can be worked on side by side.

| Step | Command | Where | What happens |
|---|---|---|---|
| 0 | `python 0_find_period.py <flight_dir>` | Terminal, then HawkEye or soloiv | Proposes candidate calibration legs with their config values; you look at their sweeps and choose one ([Section 4](#4-choose-a-calibration-leg)). |
| 1 | `./1_prepare_swp.sh configs/<case>.sh` | Terminal | Creates `cases/<case>/`, converts the Sigmet RAW files of the calibration leg to CfRadial sweep files, splits them into `fore/` and `aft/`, and writes `DATA_cns_run`. |
| 2 | `./2_hawkedit_vr.sh <case>` | Terminal | HawkEdit rebuilds the ground-relative velocity `VR` (and `SW`, `NCP`) of every sweep, fore and aft, with the cfac of the round. |
| 3 | `./3_run_navcorr.sh <case>` | Terminal | Runs one round of `cns_eldo_cai`, saves it, updates the cumulative cfac and plots all rounds. |
| 4 | `./run_navcorr.sh <case>` | Terminal | Repeats steps 2 and 3 until the corrections settle, then shows the table of step 5. |
| 5 | `./4_select_cfac.sh <case> [K "reason"]` | Terminal | Shows a table of all rounds and records the cfac you adopt. |
| 6 | `./list_cases.sh`, `./start_over.sh <case>` | Terminal | Lists all cases and where each stands; deletes one case to redo it. |

## 2. Quick start

The whole procedure for one calibration leg, once the software is set up ([Section
3](#3-one-time-setup)):

```bash
cd ~/git/tdr_navcorr
# Choose the calibration leg: candidates and their config lines, then look at them in HawkEye
~/miniconda3/envs/noaa_tdr/bin/python 0_find_period.py <flight_dir>   # periods/<flight>/
HawkEye -f $(cat periods/<flight>/C1_fore.txt)

cp configs/20241008I1_example.sh configs/<case>.sh   # then edit it (paste the config lines)
./1_prepare_swp.sh configs/<case>.sh                 # creates cases/<case>/

# All rounds: HawkEdit rebuilds VR, cns_eldo_cai finds the corrections, until they settle
./run_navcorr.sh <case>

./4_select_cfac.sh <case> <K> "<reason>"   # record the final cfac (run_navcorr.sh suggests K)

./list_cases.sh                    # all cases and what is next in each
```

`<case>` may also be given as `cases/<case>` (with tab completion). The results stay in
`cases/<case>/archive/`; nothing has to be cleared before the next calibration leg.

`run_navcorr.sh` stops when two rounds in a row find every angle correction within 0.001° and
the range delay and altitude corrections within 0.1 m, or after round 10
([Step 4](#step-4-all-the-rounds-with-run_navcorrsh)). To go one round at a time instead:

```bash
./2_hawkedit_vr.sh <case>      # HawkEdit: VR of every sweep, fore and aft, with the cfac of the round
./3_run_navcorr.sh <case>      # one round of cns_eldo_cai
```

The HawkEdit script (`lib/hawkedit/navcorr_vr.js`) does what the soloiv Editor commands of the
navigation correction guide did (`copy VEL to VG`, `remove-aircraft-motion in VG`, `copy VG to
VR`, `copy WIDTH to SW`, `copy SQI to NCP`):

```text
VR = REMOVE_AIRCRAFT_MOTION(VEL, 0, true)
SW = WIDTH
NCP = SQI
```

## 3. One-time setup

### 3.1 Software

- **Airborne-Radar-QC** navigation tools (`readnetcdf_DBZ_VR`, `cns_eldo_cai`). On Apple Silicon
  with Homebrew they build with the command below; adjust `NETCDF` and the library paths on other
  machines.

  ```bash
  cd ~/git/Airborne-Radar-QC/navigation
  make NETCDF=/opt/homebrew \
       FFLAGS="-g -fallow-argument-mismatch -std=legacy" \
       CLIBS="-L/opt/homebrew/lib -lgeotiff -ltiff" \
       CFLAGS="-g -I/opt/homebrew/include"
  ```

- **Links to the two programs** in your tdr_navcorr directory. They are machine-specific and not
  tracked by git:

  ```bash
  cd ~/git/tdr_navcorr
  ln -s /path/to/Airborne-Radar-QC/navigation/readnetcdf_DBZ_VR .
  ln -s /path/to/Airborne-Radar-QC/navigation/cns_eldo_cai .
  ```

- **RadxConvert** and **HawkEdit** (LROSE 20261006 or later; both come with `lrose-core`, also
  from Homebrew) and **ncdump** (netCDF) on your `PATH`. Step 2 runs HawkEdit without a window
  (`QT_QPA_PLATFORM=offscreen`). If HawkEdit is not on your `PATH`, set
  `HAWKEDIT=/path/to/HawkEdit`.
- **Python with numpy, netCDF4 and matplotlib** (cartopy optional, for coastlines) to find a
  calibration leg with `0_find_period.py` ([Section 4](#4-choose-a-calibration-leg)). The
  `noaa_tdr` conda environment has them: run it as `~/miniconda3/envs/noaa_tdr/bin/python
  0_find_period.py`.
- **HawkEye** (LROSE), optional, to look at the candidate calibration legs.
- **Python with numpy and netCDF4** for `tests/check_hawkedit.sh` (the `noaa_tdr` conda
  environment has them).
- **Python with matplotlib** for the convergence plot. `3_run_navcorr.sh` uses `$PYTHON` if set,
  otherwise the first of `python3`, `python` and `~/miniconda3/envs/noaa_tdr/bin/python` that can
  import matplotlib. Without one it skips the plot.

### 3.2 Check

```bash
which RadxConvert HawkEdit ncdump
HawkEdit -h | grep -e '-script' -e '-outdir'   # the command-line mode of step 2
ls -l readnetcdf_DBZ_VR cns_eldo_cai   # both should point to the built programs
```

Once on each machine, check HawkEdit against soloiv on a case of the soloiv flow (branch `main`)
whose sweeps were last edited in soloiv, for example `20241008I1_C1`:

```bash
tests/check_hawkedit.sh 20241008I1_C1
```

It rebuilds `VR` with HawkEdit and the cfac that soloiv applied, compares it gate by gate with the
soloiv sweeps and prints `PASS` or `FAIL` ([verification](hawkedit_verification.md)). It changes
nothing in the case; delete `cases/<case>/hawkedit_check/` afterwards. If it fails, stay with the
soloiv flow.

## 4. Choose a calibration leg

A calibration leg is a short stretch of one leg of the flight. What to look for:

- About **10 minutes of straight-and-level flight**.
- Clear air, where the surface shows up clearly in reflectivity, is best. Light rain is still usable.
- **No cloud or rain at flight level**, within 5 km of the aircraft. Such echo breaks
  `cns_eldo_cai` ([why the choice of calibration leg matters](why_period_matters.md)).
  `0_find_period.py` tests for it.
- Over land the surface does not move, which is ideal. Flight over the ocean is still usable (but
  see [Section 10](#10-known-issues-and-open-questions)).
- In hurricane flights, inbound and outbound legs are usually good.
- Cai et al. (2018) suggest calibration legs of at least about 5 minutes, flown smoothly at about
  3 km above ground or higher, because turbulence adds errors. Inside a hurricane, 3 km is often
  still in the cloud and rain: in flight 20241008I1 only the legs at 7 km were clear.

One calibration leg gives one pair of cfac files (fore and aft), which you then apply to the rest
of the flight.

Choosing the calibration leg takes two steps: `0_find_period.py` screens the whole flight against
these conditions and proposes candidate calibration legs with their config values (4.1), and you
then look at the sweeps of the candidates in HawkEye or soloiv before you pick one (4.2). The
script only measures what it can compute from the files; whether the surface echo really is
clean, and whether the rain is light enough, is for you to judge in the sweeps.

### 4.1 Find candidates with 0_find_period.py

```bash
cd ~/git/tdr_navcorr
~/miniconda3/envs/noaa_tdr/bin/python 0_find_period.py data/raw/TDR/Milton/20241008I1
```

The argument is the flight directory. The script reads the CfRadial sweep files of the whole
flight in its `cfrad/TM/` and `cfrad/TS/` (any depth below), and uses the directory's `TM/` and
`TS/` (Sigmet RAW) for `RAW_DIRS` in the config. It needs a python with numpy, netCDF4 and
matplotlib (cartopy, if present, draws the coastlines); the `noaa_tdr` conda environment has
them. Reading a flight of about 9000 sweeps takes about 20 s with 14 processes; the values are
then cached in `periods/<flight>/sweeps.npz`, so later runs (for example with other limits) take
a few seconds. If a flight has no CfRadial files yet, convert its RAW files first:

```bash
RadxConvert -cfradial -field DBZ -field VEL -field WIDTH -field SQI \
    -outdir <flight>/cfrad/TM -f <flight>/TM/*.RAW*   # and the same for TS
```

All the tests use `DBZ`; the flight-level echo test also needs `SQI`, `WIDTH` and `VEL`. Without
them, that test is skipped (`n/a`) and the script says so.

The script tests every 10-minute window (one start per minute) against these conditions:

| Condition | Default | Option | How it is measured |
|---|---|---|---|
| Straight | track change ≤ 5° | `--max-track` | Largest minus smallest `track` (direction over the ground). The heading may change more with the drift angle; it is printed for information. |
| No turns, smooth | \|roll\| ≤ 5° | `--max-roll` | Largest \|`roll`\| of any ray. |
| Level | altitude change ≤ 60 m | `--max-alt-change` | Largest minus smallest `altitude`. |
| High enough | ≥ 2.0 km AGL | `--min-agl` | Lowest `altitude_agl`. Cai et al. (2018) suggest about 3 km or more. |
| Surface echo | ≥ 0.5 | `--min-surface` | Fraction of the rays pointing 30° or more below the horizon whose strongest gate within 500 m of the expected surface range is ≥ 40 dBZ. |
| Little rain | ≤ 0.3 | `--max-rain` | Fraction of the gates 1 km or more above the surface, within 15 km of the aircraft, with `DBZ` ≥ 20 dBZ. |
| No echo at flight level | ≤ 500 points per sweep | `--max-insitu` | Largest count, in any sweep, of the gates that `cns_eldo_cai` keeps for its in-situ comparison: within 5 km of the aircraft, on rays within 5.7° of horizontal, with `DBZ` from −15 dBZ at 1 km (−1 dBZ at 5 km) to 60 dBZ, `SQI` ≥ 0.25, `WIDTH` ≤ 5 m/s and a `VEL`. `cns_eldo_cai` holds at most 500 per sweep ([why](why_period_matters.md)). |
| Both radars | gaps ≤ 30 s | `--max-gap` | Longest time without a fore (or aft) sweep. |

The earth-relative elevation of each ray, which the surface and rain tests need, is computed
from the rotation, tilt, roll and pitch (Lee et al. 1994); the `elevation` variable of these files
holds the tilt. The windows that meet all conditions are ranked by a score (each value over its
limit, summed, plus the roll spread over 1°; lower is better), and the best windows that do not
overlap (5 at most, `--top`) become the candidates C1, C2, … Change `--window` for another window
length.

Output, in `periods/<flight>/` (not tracked by git):

- **`candidates.png`** (Figure 4): the flight track with the candidates as thick lines (light
  blue: every window that meets all conditions), a table of the candidates, and time series of
  the altitude, heading and track, roll and pitch, the surface-echo and rain fractions, the echo
  at flight level (points per sweep, with the limit of 500), and the
  reflectivity of the rays nearest nadir and zenith (a time-height section that shows the
  surface echo near 0 km, the rain and the aircraft altitude).
- **`candidates.txt`**, also printed: for each candidate the window, how long the conditions hold
  around it, the value of each condition, the **config lines** (`CASE`, `RAW_DIRS`,
  `START_TIME`, `END_TIME`, `LAT_ORIGIN`, `LON_ORIGIN`; the origin is the mean position in the
  window), and the HawkEye commands of 4.2.
- **`C<k>_fore.txt`, `C<k>_aft.txt`**: the sweep files of candidate k.

![Candidate calibration legs for flight 20241008I1](img/candidates.png)

*Figure 4. `candidates.png` for flight 20241008I1 (N43RF). 14 of 329 windows meet all
conditions, all on the outbound leg at 7.1 km, and give two candidate calibration legs: C1,
08:34–08:44 UTC, the calibration leg of the examples in this guide (case `20241008I1_C1`), and
C2, 09:14–09:24 UTC. The legs
at 2.5–3.1 km after 09:35 fail the flight-level echo test (second panel from the bottom): the
aircraft flew in the storm's cloud and rain. Before that test was added, 34 windows passed,
including three candidates on those legs.*

To test a window of your own, for example after shifting a candidate in 4.2, give its start:

```bash
~/miniconda3/envs/noaa_tdr/bin/python 0_find_period.py <flight_dir> --check "2024-10-08 09:18:00"
```

This prints the values of that window with `ok`/`FAIL` for each condition, and marks it dashed in
the plot. For example, the window of the first calibration leg tried on flight 20241008I1
(09:18–09:28, case `20241008I1_test`) fails three conditions: a turn of about 8° at 09:24 (|roll|
up to 8.6°), and the start of a descent at 09:27 (211 m within the window).

### 4.2 Look at the candidates in HawkEye or soloiv

Before you choose a candidate, look at its sweeps, fore and aft:

- **The surface echo** is a strong, continuous line where the beam meets the surface, in every
  sweep. Gaps, a weak or blurred surface, or strong echoes just above it make the surface fit
  less reliable.
- **Rain** between the aircraft and the surface is absent or light. Heavy rain weakens the
  surface echo below it.
- **No echo near the aircraft**: none within 5 km on the rays pointing to the sides (near
  horizontal), in any sweep. A few seconds of cloud are enough to break `cns_eldo_cai`
  ([why the choice of calibration leg matters](why_period_matters.md)).
- **No turns or altitude changes** that the 10-minute statistics missed, for example near the
  ends of the window.
- **The time and position** of the first and last sweeps match the window.

**HawkEye.** `candidates.txt` gives the commands for each candidate:

```bash
HawkEye -f $(cat periods/20241008I1/C1_fore.txt)
HawkEye -f $(cat periods/20241008I1/C1_aft.txt)
```

Step through the sweeps; HawkEye shows the time and the position (latitude, longitude, altitude)
of the radar for the sweep on display.

**soloiv.** soloiv shows the sweeps of a directory, so the simplest way is to set the candidate
up as a case (Step 1) and open its `cases/<case>/fore/` and `aft/` in soloiv. The time is in the
title of each frame; the position of the radar is in the **View** window (right-click in a frame,
then View): `Radar Lat`, `Lon`, `Alt`. If the calibration leg turns out not to be good, delete
the case with `./start_over.sh <case>` and try another candidate.

If you shift the window, test it with `--check` (4.1) and put your times in the config. Then copy
the config lines of the chosen window into `configs/<case>.sh` and go on with Step 1.

## 5. Step by step

### Step 1: Set up the calibration leg

Copy the example config and edit it, or paste the config lines of the candidate you chose in
[Section 4](#4-choose-a-calibration-leg):

```bash
cp configs/20241008I1_example.sh configs/<case>.sh
```

For candidate C1 of flight 20241008I1 (Figure 4), the example of this guide:

```bash
BASE_DIR="${HOME}/git/tdr_navcorr"           # holds data/raw/TDR
CASE="20241008I1_C1"                         # name of the case -> cases/<CASE>/
RAW_DIRS=(                                   # Sigmet RAW files
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TM"
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TS"
)
START_TIME="2024-10-08 08:34:00"             # UTC
END_TIME="2024-10-08 08:44:00"
LAT_ORIGIN="26.58"                           # approx. lat/lon of the calibration leg
LON_ORIGIN="-84.06"
```

`CASE` names the case directory, so it must be a single directory name (letters, digits, `.`,
`_`, `-`), and each calibration leg needs its own. For several calibration legs of one flight,
use names such as
`20241008I1_C1` and `20241008I1_C2`. `TM` holds the fore antenna (tilt +20°) and `TS` the
aft antenna (tilt −20°). Times are UTC in the form `YYYY-MM-DD hh:mm:ss`. Then run:

```bash
./1_prepare_swp.sh configs/<case>.sh
```

The script:

1. creates the case directory `cases/<case>/`; all the paths below are inside it;
2. selects the Sigmet RAW files whose file-name time falls in the window (for example
   `3TM241008083401.RAW8K5N` is 2024-10-08 08:34:01 UTC);
3. converts them to CfRadial sweep files and moves the fore sweeps to `fore/` and the aft sweeps
   to `aft/`;
4. links all sweep files into `swp/`;
5. writes `DATA_cns_run` from `params/DATA_cns_template`, filling in the number of files, the
   date, the time window and the origin;
6. saves the config, the RadxConvert log and the tool versions in `archive/` (`config.sh`,
   `RadxConvert_swp.log`, `versions.txt`).

It refuses to run if the case is already set up (see [Step
6](#step-6-work-on-several-calibration-legs)). A window may cross 0 UTC: the stop time is then
written as HHMMSS + 240000, as `cns_eldo_cai` expects (23:55:00–00:05:00 becomes `235500
240500`).

Before going on, look at the sweep files in `cases/<case>/fore/` and `aft/`, and at the
settings in `cases/<case>/DATA_cns_run` ([Section 8](#8-default-settings-data_cns_run)).

### Step 2: Rebuild VR with HawkEdit

```bash
./2_hawkedit_vr.sh <case>
```

`run_navcorr.sh` runs this step for you before every round ([Step
4](#step-4-all-the-rounds-with-run_navcorrsh)). For round N it applies the sum of rounds 1 to N−1
(`archive/cfac.foreN−1_total_m`, `cfac.aftN−1_total_m`; none in round 1). For each antenna it:

1. converts the sweep files of `fore/` (or `aft/`) with RadxConvert into
   `hawkedit/<antenna>/in/YYYYMMDD/`, with the cfac written to the `*_correction` variables and
   without `VG`, `VR`, `SW` and `NCP`;
2. runs HawkEdit without a window on all of them with `lib/hawkedit/navcorr_vr.js`
   (`VR = REMOVE_AIRCRAFT_MOTION(VEL, 0, true)`, `SW = WIDTH`, `NCP = SQI`), which computes the
   beam angles with Solo's `radar_angles` and the cfac in the files, as soloiv does with
   `CFAC_FILES`;
3. checks that HawkEdit wrote one file per sweep, each with `VR`, `SW` and `NCP`;
4. writes them with RadxConvert to `edit/<antenna>/`, back in the 16-bit encoding that
   `readnetcdf_DBZ_VR` reads, and records the round and the cfac in `edit/<antenna>/APPLIED`.

`fore/` and `aft/` are not changed. The work files in `hawkedit/` (about 8 MB per sweep) are
removed at the end, or kept with the logs if a part fails. On case `20241008I1_C1` (259 sweeps,
a 2-core Linux machine) the step took 1–2 minutes per antenna. Why it works this way: [design
notes](design_notes.md#the-hawkedit-step).

> [!NOTE]
> `VR` must be ground-relative, with the aircraft motion removed: the default `DATA_cns_run`
> uses `VDOP = 2`, which takes `VR` as it is. The navigation code reads the fields `DBZ`, `VR`,
> `SW` and `NCP`. The TDR data have no `NCP` field, so step 2 fills it from `SQI`, as the guide's
> soloiv commands did.

### Step 3: Run one round

```bash
./3_run_navcorr.sh <case>
```

The script works in `cases/<case>/` (all the paths below are inside it). In order, it:

1. stops unless `edit/fore/APPLIED` and `edit/aft/APPLIED` say that step 2 rebuilt `VR` for this
   round, with the cfac of this round (the sum of the previous rounds; zero in round 1);
2. converts `edit/fore/` and `edit/aft/` to CfRadial in `cfradial/`, writing that cfac to the
   `*_correction` variables, fore and aft separately, and checks that every file holds `DBZ`, `VR`,
   `SW` and `NCP`;
3. runs `readnetcdf_DBZ_VR` and checks that it wrote one non-empty text file per CfRadial file
   (the program exits with status 0 even when it stops at an error);
4. updates the number of files in `DATA_cns_run`, runs `cns_eldo_cai`, and stops if any sweep had
   more than 500 in-situ points, which `cns_eldo_cai` cannot hold ([why the choice of calibration
   leg matters](why_period_matters.md)). Nothing of the round is saved then. For a `cns_eldo_cai`
   built with larger arrays, set `CNS_INSITU_MAX` to their size;
5. saves the round in `archive/` (with the sign of `drift_corr` flipped;
   [Section 7.2](#72-sign-of-the-drift-correction)), adds it to the cumulative cfac, writes
   `fore/cfac.fore` and `aft/cfac.aft` in DORADE units (altitude terms in km), keeps the rest of
   the `cns_eldo_cai` output in `archive/correctionsN/` and appends the tool versions to
   `archive/versions.txt`;
6. plots all rounds to `archive/cfac_convergence.png`, with the case name in the title, and
   opens it (not when `run_navcorr.sh` runs it: that opens it once at the end).

After each round, check the convergence plot (Figure 3). The upper panels show the correction
found in each round, which should fall toward zero. The lower panels show the cumulative cfac
after each round, which should settle. Angles are in degrees; range delay and altitude are in
metres.

![Convergence plot of the cfac corrections over ten rounds, fore and aft, with the cumulative cfac below](img/cfac_convergence.png)

*Figure 3. Convergence plot (`archive/cfac_convergence.png`) for case `20241008I1_C1`,
2024-10-08 08:34–08:44 UTC (flight 20241008I1, N43RF, Hurricane Milton), 10 rounds. Round 1
finds almost all of the range delay (−164 m fore, −130 m aft) and altitude (−103 m)
corrections. Round 2 changes them by 4–7 m and the angles by less than 0.01°. From round 3 on,
every correction is below 1 m and 0.01° (gray band), and the sums stay put: range delay
−159.2 m fore and −123.9 m aft, altitude −99.0 m, tilt 0.030° fore and 0.325° aft, rotation
angle 0.149° and 0.088°, drift 0.198°, pitch −0.057°.*

After `cns_eldo_cai`, the script prints the largest number of in-situ points in a sweep
(`in-situ points per sweep: at most 40 (limit 500)` in round 2 of this case); see item 4 above.
At the end it prints the corrections of the round, fore and aft side by side. Excerpt from
round 2 of case `20241008I1_C1` (`...` stands for lines that are 0.000):

```text
Case 20241008I1_C1, round 2 corrections (cases/20241008I1_C1/archive/cfac.*2):
  ...
  fore: range_delay_corr       =   5.469 aft: range_delay_corr       =   6.608
  ...
  fore: pressure_alt_corr      =   4.469 aft: pressure_alt_corr      =   4.469
  ...
  fore: pitch_corr             =  -0.009 aft: pitch_corr             =  -0.009
  fore: drift_corr             =   0.001 aft: drift_corr             =   0.001
  fore: rot_angle_corr         =   0.003 aft: rot_angle_corr         =   0.003
  fore: tilt_corr              =   0.008 aft: tilt_corr              =   0.006

Cumulative cfac (in cases/20241008I1_C1/):
  archive/cfac.fore2_total_m, archive/cfac.aft2_total_m (m);
  in DORADE units (altitude terms in km): fore/cfac.fore, aft/cfac.aft.
```

> [!NOTE]
> `./3_run_navcorr.sh <case> --force` skips the check in item 1, for example after you change
> only `DATA_cns_run`. A forced run is still added to the total; if that is not what you want, delete
> the last round's files from `archive/` first. The sums start from the latest `_total_m` in
> `archive/`, and the next run rewrites `fore/cfac.fore` and `aft/cfac.aft`. A forced run uses
> `edit/` as it is: the cfac in it may then not be the one that the sums assume.

### Step 4: All the rounds with run_navcorr.sh

```bash
./run_navcorr.sh <case>
```

It runs step 2 and step 3 in turn until two rounds in a row are within the tolerances, or until
round 10, then prints the table of Step 5 and the command to record the round it suggests:

| Option | Default | Meaning |
|---|---|---|
| `--angle-tol DEG` | 0.001 | Largest angle correction (tilt, rotation angle, pitch, drift, heading, roll, azimuth, elevation; fore and aft) of a round within the tolerances. |
| `--length-tol M` | 0.1 | Largest range-delay or altitude correction of such a round, in m. |
| `--settle K` | 2 | Rounds in a row within the tolerances before it stops. |
| `--max-rounds N` | 10 | Stops after round N in all. |
| `--select` | off | Also records the first of those K rounds as the final cfac with `4_select_cfac.sh`. |

The defaults follow case `20241008I1_C1`, where from round 4 on every correction stayed below 0.1
m and 0.001° ("When to stop" below); they are a starting point, not a tested threshold. Rounds
already in `archive/` count, so `run_navcorr.sh` continues a case where it stopped, also one begun
in the soloiv flow. It stops at once if a step fails, for example when `3_run_navcorr.sh` finds
echo at flight level; nothing of that round is saved. The exit status is 0 when the corrections
settled, 2 when they did not by round N, and 1 when a step failed. One line per round goes to
`archive/run_navcorr.log`.

On a 2-core Linux machine a round of case `20241008I1_C1` took 4.5–6 minutes (step 2, 1–2
minutes per antenna), and the case settled after round 5, with round 4 suggested, as chosen by
hand in the soloiv flow ([verification](hawkedit_verification.md#3-all-rounds-with-run_navcorrsh)).

To go one round at a time instead, run `./2_hawkedit_vr.sh <case>` and `./3_run_navcorr.sh
<case>` yourself and look at the convergence plot after each round.

> [!IMPORTANT]
> Every round rebuilds `VR` of every sweep of both antennas with the cfac of that round: the
> cumulative sums assume it. `3_run_navcorr.sh` stops if `edit/fore/APPLIED` or
> `edit/aft/APPLIED` names another round or another cfac.

**When to stop.** Stop when the corrections of a round are close to zero and the cumulative
values in the lower panels have settled. In case `20241008I1_C1` the angle corrections fell below
0.01° in round 2 and the range-delay and altitude corrections below 1 m in round 3; from round 4
on, all stayed below 0.1 m and 0.001°. A calibration leg whose corrections keep moving by several
metres or by 0.05° from round to round is suspect: check it for echo at flight level ([why the
choice of calibration leg matters](why_period_matters.md)). There is no fixed threshold yet
([Section 10](#10-known-issues-and-open-questions)).

With its defaults, `run_navcorr.sh` stops on the numbers above: two rounds in a row below 0.1 m
and 0.001°. A calibration leg whose corrections keep moving runs to round 10 and ends with "Not
converged".

### Step 5: Choose the final cfac

Round K tests the cfac that was applied before it, the sum of rounds 1 to K−1. As the navigation
correction guide describes, adopt the cfac whose corrections came out closest to zero. This is
not always the latest sum: `fore/cfac.fore` and `aft/cfac.aft` after the last round have not
been tested yet.

```bash
./4_select_cfac.sh <case>
```

This prints one row per round:

- `angle` (deg): the largest |correction| among the angles, fore and aft;
- `range_delay`, `alt` (m): the largest |range_delay_corr| and |pressure_alt_corr|;
- `dZsurf_sd` (m), `VDOPsurf_sd` (m/s): the spread of the surface-height and surface-Doppler
  misfits that `cns_eldo_cai` found with the applied cfac;
- `*`: the smallest value in each column. The choice is yours.

Example for case `20241008I1_C1`:

```text
round  cfac applied                angle  range_delay       alt  dZsurf_sd  VDOPsurf_sd
                                   (deg)          (m)       (m)        (m)        (m/s)
    1  zero                       0.319      163.974   103.010    142.356        1.533
    2  round 1                    0.009        6.608     4.469    133.598*       1.438*
    3  sum of rounds 1-2          0.003        0.661     0.513    133.892        1.438*
    4  sum of rounds 1-3          0.000*       0.043     0.090    133.895        1.438*
    5  sum of rounds 1-4          0.000*       0.054     0.007*   133.894        1.438*
    6  sum of rounds 1-5          0.000*       0.032*    0.016    133.893        1.438*
    7  sum of rounds 1-6          0.000*       0.054     0.007*   133.894        1.438*
    8  sum of rounds 1-7          0.000*       0.032*    0.016    133.893        1.438*
    9  sum of rounds 1-8          0.000*       0.084     0.016    133.894        1.438*
   10  sum of rounds 1-9          0.000*       0.054     0.007*   133.894        1.438*
```

From round 4 on, every round is within 0.1 m and 0.001°, so the sums of rounds 1–3 and later
differ by less than that. No round is smallest in every column. To record a choice, for example:

```bash
./4_select_cfac.sh 20241008I1_C1 4 "first round with all corrections below 0.1 m and 0.001 deg"
```

This writes the cfac tested in that round, in DORADE units (altitude terms in km), to
`cases/<case>/archive/selected/cfac.fore` and `cfac.aft`. It records the round, the reason,
the date and the table in `archive/selected/selection.txt`, and adds one line per choice to
`archive/selected/history.txt`.

To adopt the latest sum instead, run `./2_hawkedit_vr.sh <case>` and `./3_run_navcorr.sh <case>`
once more, so that it is tested as the next round. `./run_navcorr.sh <case> --select` records the
round it suggests (the first of the rounds in a row within its tolerances) with the reason given
above.

**Applying the final cfac.** This branch automates the calibration leg only. Apply
`cases/<case>/archive/selected/cfac.fore` and `cfac.aft` (DORADE units, altitude terms in km) to
the rest of the flight in soloiv as before: put the cfac file in the directory where you start
soloiv, set `CFAC_FILES` with the radar name (for example `CFAC_FILES="N43RF-TM > cfac.fore"`;
soloiv compares the first 8 characters of the instrument name), and check that soloiv prints
`Opening cfac file` before you edit. For RadxConvert or HawkEdit, use the same cfac in m,
`archive/cfac.*K−1_total_m` (the file named in `selection.txt`), as step 2 does.

### Step 6: Work on several calibration legs

A new calibration leg does not disturb the cases already there. Give its config its own `CASE`
and run Step 1:

```bash
cp configs/20241008I1_example.sh configs/20241008I1_C2.sh   # paste the config lines of C2
./1_prepare_swp.sh configs/20241008I1_C2.sh
```

Then work on each case with its own name, in any order: for example, run `./run_navcorr.sh` on
two cases in two terminals. The scripts of different cases can run at the same time, because
each writes only in its own `cases/<case>/`. Do not run two scripts on the same case at once.

To see where each case stands:

```bash
./list_cases.sh
```

```text
case                   window (UTC)                   rounds final  next
20241008I1_C1          2024-10-08 08:34:00-08:44:00       10     -  2_hawkedit_vr
20241008I1_C3          2024-10-08 09:39:00-09:49:00       11     -  2_hawkedit_vr
20241008I1_test        2024-10-08 09:18:00-09:28:00       10     -  2_hawkedit_vr
```

`rounds` is the number of rounds run, `final` the round adopted with `4_select_cfac.sh`, and
`next` what is left before the next round: `2_hawkedit_vr` means that `VR` has not yet been
rebuilt for it on both antennas (the same test as Step 3, on `edit/<antenna>/APPLIED`), and
`3_run_navcorr` that it has. `./run_navcorr.sh <case>` does both.

**Redoing a case.** To start a case over, delete it and set it up again:

```bash
cp -R cases/<case>/archive path/to/results/<case>   # if you need the rounds elsewhere
./start_over.sh <case>
./1_prepare_swp.sh configs/<case>.sh
```

`start_over.sh <case>` deletes `cases/<case>/` and nothing else, wherever you run it from. It
first lists what it will delete, says how many rounds `archive/` holds and whether a final cfac
has been selected, and deletes only if you type `yes`.

**Moving a calibration leg of the old layout.** Before case directories, the working directories
(`swp/`, `fore/`, `aft/`, `archive/`, `cfradial/`, `corrections/`, `DATA_cns_run`) were in the
tdr_navcorr directory itself. If they are still there, the scripts print a warning with the
commands to move them into a case:

```bash
mkdir -p cases/<case>
mv swp fore aft archive cfradial corrections DATA_cns_run cases/<case>/
```

Use `mv`, not `cp`: `cp` (without `-p`) changes the file times, which the soloiv flow and
`tests/check_hawkedit.sh` go by. The links in `swp/` are relative, so they move with the files.
The next `./run_navcorr.sh <case>` continues with the next round.

## 6. Files and units

Each case has its own directory, made by Step 1:

```text
cases/<case>/
├── DATA_cns_run     # cns_eldo_cai settings of this case (Section 8)
├── fore/            # fore sweep files (e.g. N43RF-TM) as step 1 wrote them, and cfac.fore
├── aft/             # aft sweep files (e.g. N43RF-TS) as step 1 wrote them, and cfac.aft
├── swp/             # links to all sweep files in fore/ and aft/
├── edit/            # fore/ and aft/ with VR, SW, NCP rebuilt by HawkEdit (this round), APPLIED
├── hawkedit/        # work files of step 2 while it runs (kept with the logs after an error)
├── cfradial/        # CfRadial files with the applied cfac, and ray text files (this round)
├── corrections/     # cns_eldo_cai output (this round)
└── archive/         # config, logs and results of every round
```

`edit/`, `cfradial/` and `corrections/` are rebuilt each round; what is kept is in `archive/`.
All the files below are in the case directory.

| File | Content | Altitude terms | Give to soloiv? |
|---|---|---|---|
| `archive/cfac.foreN`, `cfac.aftN` | Corrections found in round N (`drift_corr` sign flipped) | m | No |
| `archive/cfac.foreN_total_m`, `cfac.aftN_total_m` | Sum of rounds 1…N; applied by HawkEdit and written to the `*_correction` variables in round N+1 | m | No |
| `edit/fore/`, `edit/aft/` | Sweep files with `VR`, `SW`, `NCP` rebuilt by HawkEdit for the next round, read by Step 3; `APPLIED` (round and cfac), `log/` | – | – |
| `fore/cfac.fore`, `aft/cfac.aft` | The latest sum, in DORADE units | km | Yes |
| `archive/selected/cfac.fore`, `cfac.aft` | Final cfac chosen with `4_select_cfac.sh`, with `selection.txt` and `history.txt` | km | Yes |
| `archive/run_navcorr.log` | One line per round run by `run_navcorr.sh` | – | – |
| `archive/DATA_cns_runN`, `cns_eldo_caiN.log` | Input and log of round N | – | – |
| `archive/correctionsN/` | Other output of round N (`CORNAV_E_*`, `SIS_E_*`, `SURF_E_*`, cfac as `cns_eldo_cai` wrote it, RadxConvert log) | – | – |
| `archive/config.sh`, `RadxConvert_swp.log` | Config and conversion log of Step 1 | – | – |
| `archive/versions.txt` | Commits of tdr_navcorr and Airborne-Radar-QC and the paths of RadxConvert and HawkEdit, at Step 1 and at each round | – | – |
| `archive/cfac_convergence.png` | Plot of all rounds | – | – |

> [!IMPORTANT]
> Files whose names end in `_m` hold the altitude terms (`pressure_alt_corr`, `radar_alt_corr`)
> in metres. The DORADE correction block that soloiv reads has them in km, so giving an `_m` file
> to soloiv shifts the altitude correction by a factor of 1000. `range_delay_corr` is in metres
> in both. Why there are two kinds: [design notes](design_notes.md#altitude-terms-in-m-and-km).

The two antennas are named `N43RF-TM` (fore, tilt +20°) and `N43RF-TS` (aft, tilt −20°) on
N43RF, and `N42RF-TM` and `N42RF-TS` on N42RF. `cns_eldo_cai` tells them apart from the sign of
the tilt.

## 7. Things to know

### 7.1 Where the applied cfac is kept

Step 2 writes the cfac of the round to the `*_correction` variables of the sweep files in
`edit/`, and records the round and the cfac in `edit/<antenna>/APPLIED`. `3_run_navcorr.sh`
checks `APPLIED`, then writes the same cfac again to the `*_correction` variables when it converts
`edit/` to CfRadial, and `cns_eldo_cai` applies them to the aircraft attitude and position
([how](design_notes.md#passing-the-applied-cfac-to-cns_eldo_cai)). The sums are right only if `VR`
of every sweep was rebuilt with the cfac of the round, which is what the check in Step 3 makes
sure of. (In the soloiv flow, soloiv wrote the sweep files back with zero correction factors, and
Step 3 went by the file times instead.)

### 7.2 Sign of the drift correction

`cns_eldo_cai` solves for a heading error (`D_HEADING` in its log) and writes it as `drift_corr`.
In `cns_eldo_cai` the heading error turns the beam with the aircraft velocity fixed. In soloiv,
`drift_corr` turns the track (heading + drift) with the beam fixed: remove-aircraft-motion takes
the aircraft velocity on the beam from the tilt relative to the track (`dd_ac_vel`). The same
angle therefore changes the aircraft motion removed from `VR` by the same amount with the
opposite sign, and with `VDOP = 2` each round of `cns_eldo_cai` sees the drift applied in soloiv
as a heading error of the same sign.

Written as is, the drift correction doubled every round (0.040, 0.075, 0.149, 0.295, 0.588 and
1.171° in rounds 1–6 of the first test, case `20241008I1_test`). `3_run_navcorr.sh` therefore
flips the sign of `drift_corr` when it saves a round. HawkEdit, with `SoloII = true` in step 2,
computes the beam angles as soloiv does and gives the same `VR`
([verification](hawkedit_verification.md)), so the same flip applies. `corrections/` and `archive/correctionsN/` keep the values as `cns_eldo_cai` wrote
them. Pitch, rotation and tilt corrections have the same sign in both programs.

### 7.3 Version record

Each run of `1_prepare_swp.sh` and `3_run_navcorr.sh` appends to `archive/versions.txt` the
commit and branch of tdr_navcorr and Airborne-Radar-QC (marked "uncommitted changes" if a
checkout has any) and the paths of RadxConvert and HawkEdit (with Homebrew they hold the LROSE
version, e.g. `.../lrose-core/core-20261006/bin/HawkEdit`). A checkout with uncommitted changes
cannot be rebuilt exactly, so commit the tools before a run whose results you will publish.

## 8. Default settings (DATA_cns_run)

`1_prepare_swp.sh` writes `cases/<case>/DATA_cns_run` from `params/DATA_cns_template` and fills
in lines 3–6. The rest follows the navigation correction guide. Edit `DATA_cns_run` after Step 1
if a calibration leg needs something different; the file used in each round is saved as
`archive/DATA_cns_runN`.

Lines 1–2 name the output and input directories relative to the case directory
(`./corrections`, `./cfradial`), where Step 3 runs `cns_eldo_cai`. Keep them so:
`cns_eldo_cai` holds these names in 60 characters, and an absolute path to a case directory is
longer.

| Line | Setting | Default | Notes |
|---|---|---|---|
| 3–6 | Number of files, date, time window, origin | Filled in by Step 1 | Line 3 is updated each round. Rays outside the time window are not used. |
| 7 | Gates to dismiss | 1–5 | The first gates near the aircraft are noisy. |
| 8 | Range used | 0–40 km | |
| 9 | Aircraft altitude | 1 (`altitude`) | 2 uses `altitude_agl`. |
| 10 | Surface reflectivity range | +5 dBZ (at 10 km) to 60 dBZ | |
| 11 | VDOP | 2 | `VR` is already ground-relative (Step 2). |
| 13 | Weights: surface height, surface Doppler, in-situ wind | 1, 1, 0 | See [Section 10](#10-known-issues-and-open-questions) for calibration legs over the ocean. |
| 15–20 | Errors solved for | Tilt and rotation (fore, aft), pitch, heading, range delay (fore, aft), aircraft altitude | Not solved: horizontal position (dX, dY) and ground speed (dVH), whose error is taken as zero. |
| 24–29 | Initial guesses | All 0 | |
| 31 | Surface | Constant 0 km, no terrain map | Suits flights over the ocean. |

Built into `cns_eldo_cai`, not set in `DATA_cns_run`: only gates with `NCP` ≥ 0.25 and `SW` ≤
5 m/s are used. The TDR data have no `NCP` field, but `readnetcdf_DBZ_VR` needs one, so Step 2
fills it from `SQI`.

## 9. Troubleshooting

| Message | Cause and fix |
|---|---|
| `Error: no CfRadial sweep files in <flight>/cfrad/TM or TS` (`0_find_period.py`) | The flight has no whole-flight CfRadial files yet. Convert its Sigmet RAW files with RadxConvert ([Section 4.1](#41-find-candidates-with-0_find_periodpy)). |
| `No window meets all criteria` (`0_find_period.py`) | No 10-minute window passes every condition. The `FAIL` values of a window near a leg (`--check`) show which limit stops it; relax that one (`--max-track`, `--max-rain`, …) or try a shorter `--window`, and look at the result in HawkEye. |
| `Warning: K of M sweep files have no SQI, WIDTH or VEL` (`0_find_period.py`) | The CfRadial files of the flight were converted with `DBZ` only, so the flight-level echo is not tested (`n/a`). Convert them again with the fields of [Section 4.1](#41-find-candidates-with-0_find_periodpy) and run with `--refresh`. |
| `# Warning: no Sigmet RAW directory …` in the config lines | The flight directory has no `TM/` or `TS/` with the RAW files. Set `RAW_DIRS` in the config by hand. |
| `Error: K field(s) missing in the sweep files:` | `VR`, `SW` or `NCP` is missing in the files listed. Run `./2_hawkedit_vr.sh <case>` (or `./run_navcorr.sh <case>`). |
| `Error: readnetcdf_DBZ_VR wrote K of M text files` | See `cases/<case>/cfradial/readnetcdf.log`; the program stops at the first missing variable. `No variable named eastward_wind found`: the sweep files lost the winds. `Failed to read dbz` with netCDF return value −60: the fields are 32-bit floats (HawkEdit output not written back to 16 bits); run `./2_hawkedit_vr.sh <case>` again rather than converting `edit/` yourself. |
| `Error: VR in cases/<case>/edit/fore/ (aft/) was not rebuilt for round N` | `edit/<antenna>/APPLIED` names another round or another cfac, or is missing. Run `./2_hawkedit_vr.sh <case>`, or use `--force` ([Step 3](#step-3-run-one-round)). |
| `Error: case <case> is already set up` (Step 1) | The config's `CASE` names a case that exists. Give a new calibration leg its own `CASE`, or delete the case with `./start_over.sh <case>` to redo it. |
| `Error: no case '<case>'` | There is no `cases/<case>/`. The message lists the cases; so does `./list_cases.sh`. |
| `Warning: … holds working directories of the old layout` | Move them into a case directory ([Step 6](#step-6-work-on-several-calibration-legs)). |
| `Error: cannot get one radar name from the sweep file names` | `fore/` or `aft/` holds files of more than one radar, or names not in the form `cfrad.<start>_to_<end>_<radar>_<scan>.nc`. |
| `Error: no raw files between …` | Check `RAW_DIRS` and the window (UTC). Files are selected by the time in the Sigmet file name. |
| `Error: cns_eldo_cai failed` | See `cases/<case>/corrections/cns_eldo_cai.log`. Check the date, time window and origin in `cases/<case>/DATA_cns_run`. |
| `Error: in K of M sweeps, cns_eldo_cai found more than 500 in-situ points` | The calibration leg has cloud or rain within 5 km of the aircraft, at flight level. `cns_eldo_cai` overflows its arrays and its corrections are wrong; nothing was saved. Choose a calibration leg in clear air, or shift the window around the sweeps with echo ([why the choice of calibration leg matters](why_period_matters.md)). |
| `Error: HawkEdit not found` | Put the `bin` directory of LROSE on your `PATH`, or set `HAWKEDIT=/path/to/HawkEdit` ([Section 3.1](#31-software)). |
| `Error: HawkEdit failed (exit status K)` | See `cases/<case>/hawkedit/<antenna>/HawkEdit.log`. If it says that Qt could not load the platform plugin `offscreen`, run with `HAWKEDIT_QPA=cocoa` on macOS (`xcb` on Linux with a display); HawkEdit may then open windows briefly. |
| `Error: HawkEdit wrote K of M sweep files` | HawkEdit edited only some files. It reads the files from `YYYYMMDD/` subdirectories of `hawkedit/<antenna>/in/`; see `HawkEdit.log` there, for files it skipped (`No matching sweep angle`). |
| `Error: HawkEdit did not finish in N s and was stopped` | HawkEdit may have shown a message box (an error) without a window to show it in. See `HawkEdit.log`; set `HAWKEDIT_TIMEOUT` higher only if it was still working. |
| `Error: VR, SW or NCP missing in the HawkEdit output` | The script `lib/hawkedit/navcorr_vr.js` was changed, or HawkEdit could not find `VEL`, `WIDTH` or `SQI` in the sweep files. |
| `Not converged by round N` (`run_navcorr.sh`) | The corrections did not settle. Look at the convergence plot and the calibration leg ([why the choice of calibration leg matters](why_period_matters.md)), or raise `--max-rounds`. |
| `Warning: no python with matplotlib found` | Set `PYTHON=/path/to/python`. The round itself was saved. |

## 10. Known issues and open questions

### Known issues

- **Echo at flight level breaks `cns_eldo_cai`.** It keeps at most 500 in-situ points per sweep
  and does not check the count; past that, its corrections are wrong. `0_find_period.py` rejects
  such windows and `3_run_navcorr.sh` stops when this happens. See
  [why the choice of calibration leg matters](why_period_matters.md).
- **HawkEdit not yet run on macOS.** The HawkEdit step was checked in a Linux workspace with the
  LROSE 20261006 Ubuntu package. Run `tests/check_hawkedit.sh` on your Mac once
  ([Section 3.2](#32-check)).
- **HawkEdit's command-line mode has rough edges** (it edits only the first file unless the files
  are in `YYYYMMDD/` directories; `VR = VG` writes nothing; it writes 32-bit floats). Step 2 works
  around them; if a later LROSE release changes them, `tests/check_hawkedit.sh` shows it. See
  [verification](hawkedit_verification.md#hawkedit-behaviours-that-the-scripts-work-around).
- **File selection relies on the Sigmet file name.** RadxConvert's archive mode cannot select
  these files by time.

### Open questions (under investigation)

- **Calibration legs over the ocean.** The default settings assume that the surface Doppler
  velocity is zero, but the sea surface moves, especially in a hurricane. Cai et al. (2018)
  recommend dropping that condition over the ocean and using the surface height together with the
  in-situ wind instead (weights 1, 0, 1). Before switching, look at the in-situ comparison in
  `cns_eldo_caiN.log` (`dVINSITU`): in round 10 of case `20241008I1_C1`, the mean difference per
  sweep was +6.8 to +16.0 m/s fore and −14.7 to −5.4 m/s aft, from about 25 points per sweep. Why
  the two antennas differ, in opposite directions, should be understood first.
- **When to stop.** There is no fixed threshold for "close to zero". The defaults of
  `run_navcorr.sh` (0.001°, 0.1 m, two rounds in a row) come from one case. Record your reason
  with `4_select_cfac.sh` so that choices can be compared across calibration legs.
- **Large first-round corrections.** In case `20241008I1_C1` the range delay (−164 m fore,
  −130 m aft) and the aircraft altitude (−103 m) took almost all of their value after 10 rounds
  (−159 m, −124 m and −99 m) in round 1. Whether the `altitude` variable is pressure or GPS
  altitude matters for these terms; comparing `altitude` with `altitude_agl` over the ocean would
  tell. A calibration leg at 3.1 km of the same flight, run with larger arrays in
  `cns_eldo_cai`, gave about 100 m more
  ([why the choice of calibration leg matters](why_period_matters.md#still-open)).

## 11. References

- Airborne-Radar-QC (navigation code and Solo scripts): <https://github.com/mmbell/Airborne-Radar-QC>
- Navigation correction guide (navcorr_guide_doc.docx):
  <https://github.com/NCAR/lrose-HawkEdit/blob/main/navcorr_guide_doc.docx>
- LROSE (RadxConvert, HawkEdit): <https://github.com/NCAR/lrose-core>; HawkEdit notes on
  navigation corrections: <https://github.com/NCAR/lrose-HawkEdit>

Bell, M. M., W.-C. Lee, C. A. Wolff, and H. Cai, 2013: A Solo-based automated quality control
algorithm for airborne tail Doppler radar data. *J. Appl. Meteor. Climatol.*, **52**, 2509–2528,
<https://doi.org/10.1175/JAMC-D-12-0283.1>.

Cai, H., W.-C. Lee, M. M. Bell, C. A. Wolff, X. Tang, and F. Roux, 2018: A generalized navigation
correction method for airborne Doppler radar data. *J. Atmos. Oceanic Technol.*, **35**,
1999–2017, <https://doi.org/10.1175/JTECH-D-18-0028.1>.

Georgis, J.-F., F. Roux, and P. H. Hildebrand, 2000: Observation of precipitating systems over
complex orography with meteorological Doppler radars: A feasibility study. *Meteor. Atmos.
Phys.*, **72**, 185–202.

Lee, W.-C., P. Dodge, F. D. Marks Jr., and P. H. Hildebrand, 1994: Mapping of airborne Doppler
radar data. *J. Atmos. Oceanic Technol.*, **11**, 572–578.

Testud, J., P. H. Hildebrand, and W.-C. Lee, 1995: A procedure to correct airborne Doppler radar
data for navigation errors using the echo returned from the earth's surface. *J. Atmos. Oceanic
Technol.*, **12**, 800–820.
