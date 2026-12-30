# tdr_navcorr User Guide

Navigation and pointing corrections (cfac) for the NOAA P-3 Tail Doppler Radar.
Applies to tdr_navcorr with case directories (`cases/<case>/`, December 8, 2026) and later. Last
updated December 29, 2026.

> [!NOTE]
> **Status.** The workflow has been tested on calibration legs of one flight so far,
> 20241008I1 (N43RF, Hurricane Milton): candidate C1, 08:34–08:44 UTC (case `20241008I1_C1`),
> which is the example in this guide, and 09:18–09:28 UTC (case `20241008I1_test`). A calibration
> leg at 3.1 km, 09:39–09:49 UTC (case `20241008I1_C3`), did not converge because of echo at
> flight level ([why the choice of calibration leg matters](why_period_matters.md)). The sign
> change of `drift_corr` ([Section 7.2](#72-sign-of-the-drift-correction)) has not yet been
> checked on N42RF or on other flights.

tdr_navcorr finds the navigation and pointing corrections (cfac files) for the fore and aft
antennas of the NOAA P-3 Tail Doppler Radar (TDR) from a *calibration leg*: a short stretch,
about 10 minutes, of straight-and-level flight on one leg of the flight. The scripts wrap the
navigation code of [Airborne-Radar-QC](https://github.com/mmbell/Airborne-Radar-QC) and keep
track of the rounds, the sums and the units. The only manual part is rebuilding the Doppler
velocity in soloiv between rounds.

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

The correction is iterative. Each round finds the errors that remain with the cfac applied in
soloiv before it, and the cfac for the next round is the sum of all rounds so far. You repeat
rounds until the corrections are close to zero, then adopt the cfac that tested best.

Each calibration leg is a *case*, named by `CASE` in its config. A case has its own working
directory, `cases/<case>/`, and every script after Step 1 takes the case name as its first
argument, so several calibration legs (for example on the outbound and inbound legs of a flight)
can be worked on side by side.

| Step | Command | Where | What happens |
|---|---|---|---|
| 0 | `python 0_find_period.py <flight_dir>` | Terminal, then HawkEye or soloiv | Proposes candidate calibration legs with their config values; you look at their sweeps and choose one ([Section 4](#4-choose-a-calibration-leg)). |
| 1 | `./1_prepare_swp.sh configs/<case>.sh` | Terminal | Creates `cases/<case>/`, converts the Sigmet RAW files of the calibration leg to CfRadial sweep files, splits them into `fore/` and `aft/`, and writes `DATA_cns_run`. |
| 2 | `./2_prepare_solo_edit.sh <case> fore`, then `aft` | Terminal, then soloiv (by hand) | Rebuilds the ground-relative velocity `VR` in every sweep (and `SW`, `NCP` in round 1). |
| 3 | `./3_run_navcorr.sh <case>` | Terminal | Runs one round of `cns_eldo_cai`, saves it, updates the cumulative cfac and plots all rounds. |
| 4 | Steps 2 and 3 again | soloiv, then terminal | Applies the latest cumulative cfac in soloiv and tests it in the next round. |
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

# Round 1: rebuild VR in soloiv, fore and aft
./2_prepare_solo_edit.sh <case> fore   # start soloiv here, run the 5 commands, exit
./2_prepare_solo_edit.sh <case> aft    # same for aft, exit
./3_run_navcorr.sh <case>

# Rounds 2, 3, ...: apply the latest cfac, rebuild VR, run the next round
./2_prepare_solo_edit.sh <case> fore   # check "Opening cfac file", run the 3 commands, exit
./2_prepare_solo_edit.sh <case> aft
./3_run_navcorr.sh <case>          # repeat until the corrections are close to zero

./4_select_cfac.sh <case>                  # table of all rounds
./4_select_cfac.sh <case> <K> "<reason>"   # record the final cfac

./list_cases.sh                    # all cases and what is next in each
```

`<case>` may also be given as `cases/<case>` (with tab completion). The results stay in
`cases/<case>/archive/`; nothing has to be cleared before the next calibration leg.

soloiv Editor commands, run on all sweeps (First Sweep to Last Sweep):

**Round 1** (all five):

```text
copy VEL to VG
remove-aircraft-motion in VG
copy VG to VR
copy WIDTH to SW
copy SQI to NCP
```

**Round 2 onward** (first three only):

```text
copy VEL to VG
remove-aircraft-motion in VG
copy VG to VR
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

- **RadxConvert** (LROSE) and **ncdump** (netCDF) on your `PATH`.
- **Python with numpy, netCDF4 and matplotlib** (cartopy optional, for coastlines) to find a
  calibration leg with `0_find_period.py` ([Section 4](#4-choose-a-calibration-leg)). The
  `noaa_tdr` conda environment has them: run it as `~/miniconda3/envs/noaa_tdr/bin/python
  0_find_period.py`.
- **HawkEye** (LROSE), optional, to look at the candidate calibration legs.
- **Python with matplotlib** for the convergence plot. `3_run_navcorr.sh` uses `$PYTHON` if set,
  otherwise the first of `python3`, `python` and `~/miniconda3/envs/noaa_tdr/bin/python` that can
  import matplotlib. Without one it skips the plot.
- **soloiv**, branch `fix/issue-25-editor-bugs` or later. Older versions save an edit as a new
  file, ignore `CFAC_FILES` and drop the wind variables. If your soloiv checkout is not
  `~/git/soloiv`, set `SOLOIV_DIR` so that its version is recorded.

### 3.2 Check

```bash
which RadxConvert ncdump
ls -l readnetcdf_DBZ_VR cns_eldo_cai   # both should point to the built programs
```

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

### Step 2: Rebuild VR in soloiv (round 1)

Do this for the fore antenna, then for the aft antenna.

1. Run `./2_prepare_solo_edit.sh <case> fore`. It opens a new shell in `cases/<case>/fore/` and
   prints the case, the radar name, taken from the sweep file names, and the commands. The
   prompt of that shell starts with `[navcorr <case> fore]`, so that shells of different cases
   are not mixed up. In round 1 there is no cfac file yet, so `CFAC_FILES` is left unset.
2. Start soloiv from that shell and open the sweeps.
3. Right-click in the soloiv window and choose **Editor** (Figure 1a).
4. Paste the five round-1 commands into **Commands For Each Ray**. Click **First Sweep** and
   **Last Sweep** (Start Time shows 0 and Stop Time −1), then **OK Do It!** (Figure 2). It takes
   a few seconds.
5. To check, right-click and choose **Parameters + Colors**: `VG`, `VR`, `SW` and `NCP` should
   be listed (Figure 1b).
6. Close soloiv and type `exit`. You are back in tdr_navcorr, and `CFAC_FILES` is gone with that
   shell. Repeat with `./2_prepare_solo_edit.sh <case> aft`.

![soloiv right-click menu with the Editor entry](img/soloiv_menu.png)
![soloiv Parameters and Colors window listing VG, VR, SW and NCP](img/soloiv_parameters.png)

*Figure 1. (a) Right-click menu of soloiv, with Editor. (b) Parameters + Colors after the
round-1 commands: VG, VR, SW and NCP are listed.*

![soloiv Editor with the round-1 commands and the First Sweep and Last Sweep buttons](img/soloiv_editor.png)

*Figure 2. soloiv Editor with the round-1 commands in Commands For Each Ray. First Sweep and
Last Sweep set Start Time 0 and Stop Time −1, so OK Do It! applies the commands to all sweeps.*

> [!NOTE]
> `VR` must be ground-relative, with the aircraft motion removed: the default `DATA_cns_run`
> uses `VDOP = 2`, which takes `VR` as it is. The navigation code reads the fields `DBZ`, `VR`,
> `SW` and `NCP`. Always edit in `fore/` and `aft/`, where `2_prepare_solo_edit.sh` starts the
> shell, not through the links in `swp/` ([why](design_notes.md#sweep-files-cfradial1-in-fore-and-aft)).

### Step 3: Run one round

```bash
./3_run_navcorr.sh <case>
```

The script works in `cases/<case>/` (all the paths below are inside it). In order, it:

1. from round 2 on, stops unless every sweep file in `fore/` and in `aft/` has changed since the
   previous round, and lists the files that have not;
2. converts `swp/` to CfRadial in `cfradial/`, writing the cfac applied in soloiv (the sum of the
   previous rounds; zero in round 1) to the `*_correction` variables, fore and aft separately,
   and checks that every file holds `DBZ`, `VR`, `SW` and `NCP`;
3. runs `readnetcdf_DBZ_VR` and checks that it wrote one non-empty text file per CfRadial file
   (the program exits with status 0 even when it stops at an error);
4. updates the number of files in `DATA_cns_run`, runs `cns_eldo_cai`, and stops if any sweep had
   more than 500 in-situ points, which `cns_eldo_cai` cannot hold ([why the choice of calibration
   leg matters](why_period_matters.md)). Nothing of the round is saved then. For a `cns_eldo_cai`
   built with larger arrays, set `CNS_INSITU_MAX` to their size;
5. saves the round in `archive/` (with the sign of `drift_corr` flipped for soloiv;
   [Section 7.2](#72-sign-of-the-drift-correction)), adds it to the cumulative cfac, writes
   `fore/cfac.fore` and `aft/cfac.aft` for soloiv, keeps the rest of the `cns_eldo_cai` output in
   `archive/correctionsN/` and appends the tool versions to `archive/versions.txt`;
6. plots all rounds to `archive/cfac_convergence.png`, with the case name in the title, and
   opens it.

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
  for soloiv (altitude terms in km): fore/cfac.fore, aft/cfac.aft.
```

> [!NOTE]
> `./3_run_navcorr.sh <case> --force` skips the check in item 1, for example after you change
> only `DATA_cns_run`. A forced run is still added to the total; if that is not what you want, delete
> the last round's files from `archive/` first. The sums start from the latest `_total_m` in
> `archive/`, and the next run rewrites `fore/cfac.fore` and `aft/cfac.aft`.

### Step 4: Apply the corrections and repeat

1. Run `./2_prepare_solo_edit.sh <case> fore`. `CFAC_FILES` now names `cfac.fore` in
   `cases/<case>/fore/`, the cumulative cfac written by the last round of that case.
2. Start soloiv from that shell. When it reads the sweeps it must print
   `Opening cfac file: cfac.fore`. If it does not, the cfac is **not** applied: soloiv says
   nothing when the radar name in `CFAC_FILES` does not match the files. Quit and check the
   radar name.
3. In the Editor, run the first three commands on all sweeps: `copy VEL to VG`,
   `remove-aircraft-motion in VG`, `copy VG to VR`.
4. Close soloiv, type `exit`, and do the same with `./2_prepare_solo_edit.sh <case> aft`.
5. Run `./3_run_navcorr.sh <case>`.

> [!IMPORTANT]
> Re-edit every sweep of both antennas before each round. The cumulative sums assume it: a radar
> left out would get the same correction added to its total twice. `3_run_navcorr.sh` stops if
> any sweep file in `fore/` or `aft/` has not changed since the previous round.

**When to stop.** Stop when the corrections of a round are close to zero and the cumulative
values in the lower panels have settled. In case `20241008I1_C1` the angle corrections fell below
0.01° in round 2 and the range-delay and altitude corrections below 1 m in round 3; from round 4
on, all stayed below 0.1 m and 0.001°. A calibration leg whose corrections keep moving by several
metres or by 0.05° from round to round is suspect: check it for echo at flight level ([why the
choice of calibration leg matters](why_period_matters.md)). There is no fixed threshold yet
([Section 10](#10-known-issues-and-open-questions)).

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

To adopt the latest sum instead, apply it in soloiv and run `./3_run_navcorr.sh <case>` once
more, so that it is tested as the next round.

**Applying the final cfac.** Apply `cases/<case>/archive/selected/cfac.fore` and `cfac.aft` to the rest of
the flight in soloiv, the same way as in Step 4: put the cfac file in the directory where you
start soloiv, set `CFAC_FILES` with the radar name (for example
`CFAC_FILES="N43RF-TM > cfac.fore"`; soloiv compares the first 8 characters of the instrument
name), and check that soloiv prints `Opening cfac file` before you edit. `apply_cfac_all.sh`
does this for one directory of sweep files and records which cfac was applied: see [Applying the
final cfac to a flight](apply_cfac_all.md).

### Step 6: Work on several calibration legs

A new calibration leg does not disturb the cases already there. Give its config its own `CASE`
and run Step 1:

```bash
cp configs/20241008I1_example.sh configs/20241008I1_C2.sh   # paste the config lines of C2
./1_prepare_swp.sh configs/20241008I1_C2.sh
```

Then work on each case with its own name, in any order: for example, rebuild `VR` for one case
in soloiv while a round of another case runs in a second terminal. The scripts of different
cases can run at the same time, because each writes only in its own `cases/<case>/`. Do not run
two scripts on the same case at once.

To see where each case stands:

```bash
./list_cases.sh
```

```text
case                   window (UTC)                   rounds final  next
20241008I1_C1          2024-10-08 08:34:00-08:44:00       10     -  soloiv: fore aft
20241008I1_C3          2024-10-08 09:39:00-09:49:00       11     -  soloiv: fore aft
20241008I1_test        2024-10-08 09:18:00-09:28:00       10     -  soloiv: fore aft
```

`rounds` is the number of rounds run, `final` the round adopted with `4_select_cfac.sh`, and
`next` what is left before the next round: `soloiv: fore aft` names the antennas whose sweep
files have not all been re-edited since Step 1 or the last round (the same test as Step 3), and
`3_run_navcorr` means both have.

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

Use `mv`, not `cp`: Step 3 compares the times of the sweep files with the last round, and `cp`
(without `-p`) changes them. The links in `swp/` are relative, so they move with the files. The
next `./3_run_navcorr.sh <case>` continues with the next round.

## 6. Files and units

Each case has its own directory, made by Step 1:

```text
cases/<case>/
├── DATA_cns_run     # cns_eldo_cai settings of this case (Section 8)
├── fore/            # fore sweep files (e.g. N43RF-TM), edited in soloiv, and cfac.fore
├── aft/             # aft sweep files (e.g. N43RF-TS), edited in soloiv, and cfac.aft
├── swp/             # links to all sweep files in fore/ and aft/
├── cfradial/        # CfRadial files with the applied cfac, and ray text files (this round)
├── corrections/     # cns_eldo_cai output (this round)
└── archive/         # config, logs and results of every round
```

`cfradial/` and `corrections/` are rebuilt each round; what is kept is in `archive/`. All the
files below are in the case directory.

| File | Content | Altitude terms | Give to soloiv? |
|---|---|---|---|
| `archive/cfac.foreN`, `cfac.aftN` | Corrections found in round N (`drift_corr` sign flipped) | m | No |
| `archive/cfac.foreN_total_m`, `cfac.aftN_total_m` | Sum of rounds 1…N; written to the `*_correction` variables in round N+1 | m | No |
| `fore/cfac.fore`, `aft/cfac.aft` | The latest sum, for soloiv | km | Yes |
| `archive/selected/cfac.fore`, `cfac.aft` | Final cfac chosen with `4_select_cfac.sh`, with `selection.txt` and `history.txt` | km | Yes |
| `archive/DATA_cns_runN`, `cns_eldo_caiN.log` | Input and log of round N | – | – |
| `archive/correctionsN/` | Other output of round N (`CORNAV_E_*`, `SIS_E_*`, `SURF_E_*`, cfac as `cns_eldo_cai` wrote it, RadxConvert log) | – | – |
| `archive/config.sh`, `RadxConvert_swp.log` | Config and conversion log of Step 1 | – | – |
| `archive/versions.txt` | Commits of tdr_navcorr, soloiv and Airborne-Radar-QC and the RadxConvert path, at Step 1 and at each round | – | – |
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

### 7.1 What soloiv stores in the sweep files

When soloiv saves an edit made with a cfac from `CFAC_FILES`, it also writes the cfac to the
`*_correction` variables of the sweep file, in place of any values already there. This starts with
soloiv commit `c14bcbb` (December 29, 2026). Older versions apply the cfac to `VR` but do not
record it in the file.

| In the sweep file | After an edit with a cfac |
|---|---|
| `VG`, `VR` | Aircraft motion removed with the cfac applied |
| `*_correction` | The cfac, with the altitude terms in km as in the cfac file, although the variables are labelled in metres |
| `azimuth`, `elevation`, `track_rel_*` | Unchanged: the cfac is not applied to them |
| `range` | Unchanged: `range_delay_corr` is only recorded, in `range_correction` |

soloiv corrects the angles and ranges in memory each time it reads a file, so editing a sweep
again does not apply the cfac twice. A program that takes `azimuth`, `elevation` and `range`
straight from the file gets uncorrected beam positions.

If no name in `CFAC_FILES` matches the radar, soloiv uses the corrections stored in the file,
which are those of the last edit, not the new ones. So still check that it prints
`Opening cfac file`. To see which cfac a sweep file holds:

```bash
ncdump -v range_correction,pitch_correction,drift_correction,rotation_correction,tilt_correction \
    cases/<case>/fore/cfrad.<...>.nc | sed -n '/^data:/,$p'
```

`3_run_navcorr.sh` does not use the values that soloiv stored. When it converts `swp/` to
CfRadial, it replaces them with the sum of the previous rounds, because `cns_eldo_cai` needs the
altitude terms in metres and older soloiv stored nothing. `cns_eldo_cai` then applies them to the
aircraft attitude and position
([how](design_notes.md#passing-the-applied-cfac-to-cns_eldo_cai)). This is right only if every
sweep was re-edited with `fore/cfac.fore` and `aft/cfac.aft` from the previous round. Step 3 checks
that every sweep file was changed since then, but not which cfac it holds.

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
flips the sign of `drift_corr` when it saves a round. `corrections/` and `archive/correctionsN/` keep the values as `cns_eldo_cai` wrote
them. Pitch, rotation and tilt corrections have the same sign in both programs.

### 7.3 Version record

Each run of `1_prepare_swp.sh` and `3_run_navcorr.sh` appends to `archive/versions.txt` the
commit and branch of tdr_navcorr, soloiv and Airborne-Radar-QC (marked "uncommitted changes" if a
checkout has any) and the path of RadxConvert (with Homebrew it holds the LROSE version, e.g.
`.../lrose-core/core-20261006/bin/RadxConvert`). The soloiv entry is the checkout when the round
runs (`SOLOIV_DIR`, [Section 3.1](#31-software)), which is the one used in soloiv unless it was
rebuilt in between. A checkout with uncommitted changes cannot be
rebuilt exactly, so commit the tools before a run whose results you will publish.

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
| `Error: K field(s) missing in the sweep files:` | Step 2 has not been done on the files listed. Run it on all sweeps of both antennas. |
| `Error: readnetcdf_DBZ_VR wrote K of M text files` | See `cases/<case>/cfradial/readnetcdf.log`; the program stops at the first missing variable. `No variable named eastward_wind found` means an older soloiv dropped the winds: rebuild soloiv. |
| `Error: K of M sweep files in cases/<case>/fore/ (aft/) not changed since round N:` | The cfac of the previous round was not applied to all sweeps of that antenna. Apply it with `./2_prepare_solo_edit.sh <case> fore` (or `aft`), or use `--force`. |
| `Error: case <case> is already set up` (Step 1) | The config's `CASE` names a case that exists. Give a new calibration leg its own `CASE`, or delete the case with `./start_over.sh <case>` to redo it. |
| `Error: no case '<case>'` | There is no `cases/<case>/`. The message lists the cases; so does `./list_cases.sh`. |
| `Error: this is already the step-2 shell of …` | `2_prepare_solo_edit.sh` was run inside a step-2 shell. Type `exit` first. |
| `Warning: … holds working directories of the old layout` | Move them into a case directory ([Step 6](#step-6-work-on-several-calibration-legs)). |
| `Error: cannot get one radar name from the sweep file names` | `fore/` or `aft/` holds files of more than one radar, or names not in the form `cfrad.<start>_to_<end>_<radar>_<scan>.nc`. |
| `Error: no raw files between …` | Check `RAW_DIRS` and the window (UTC). Files are selected by the time in the Sigmet file name. |
| `Error: cns_eldo_cai failed` | See `cases/<case>/corrections/cns_eldo_cai.log`. Check the date, time window and origin in `cases/<case>/DATA_cns_run`. |
| `Error: in K of M sweeps, cns_eldo_cai found more than 500 in-situ points` | The calibration leg has cloud or rain within 5 km of the aircraft, at flight level. `cns_eldo_cai` overflows its arrays and its corrections are wrong; nothing was saved. Choose a calibration leg in clear air, or shift the window around the sweeps with echo ([why the choice of calibration leg matters](why_period_matters.md)). |
| soloiv: `Unable to open cfac.fore` | `CFAC_FILES` names a file that is not there. Start soloiv from the shell that `2_prepare_solo_edit.sh` opens. |
| soloiv does not print `Opening cfac file` (round 2 on) | The radar name in `CFAC_FILES` does not match the files, so the new cfac was not applied; soloiv uses the corrections stored in the files, if any ([Section 7.1](#71-what-soloiv-stores-in-the-sweep-files)). Quit soloiv and check the name. |
| `Warning: no python with matplotlib found` | Set `PYTHON=/path/to/python`. The round itself was saved. |

## 10. Known issues and open questions

### Known issues

- **Echo at flight level breaks `cns_eldo_cai`.** It keeps at most 500 in-situ points per sweep
  and does not check the count; past that, its corrections are wrong. `0_find_period.py` rejects
  such windows and `3_run_navcorr.sh` stops when this happens. See
  [why the choice of calibration leg matters](why_period_matters.md).
- **radarqc cannot replace soloiv yet.** Airborne-Radar-QC's Ruby interface (`radarqc`) has
  `setNavigationCorrections` and `removeAircraftMotion`, but its DORADE reader fails on
  Radx-written DORADE ("Seek Error").
- **File selection relies on the Sigmet file name.** RadxConvert's archive mode cannot select
  these files by time.
- **Older soloiv** saves an edit as a new file, does not apply `CFAC_FILES` and drops the winds.
  Use `fix/issue-25-editor-bugs` or later.

### Open questions (under investigation)

- **Calibration legs over the ocean.** The default settings assume that the surface Doppler
  velocity is zero, but the sea surface moves, especially in a hurricane. Cai et al. (2018)
  recommend dropping that condition over the ocean and using the surface height together with the
  in-situ wind instead (weights 1, 0, 1). Before switching, look at the in-situ comparison in
  `cns_eldo_caiN.log` (`dVINSITU`): in round 10 of case `20241008I1_C1`, the mean difference per
  sweep was +6.8 to +16.0 m/s fore and −14.7 to −5.4 m/s aft, from about 25 points per sweep. Why
  the two antennas differ, in opposite directions, should be understood first.
- **When to stop.** There is no fixed threshold for "close to zero". Record your reason with
  `4_select_cfac.sh` so that choices can be compared across calibration legs.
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
