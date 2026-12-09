# Navigation correction for NOAA P-3 TDR

This repository retrieves navigation and pointing corrections (cfac files) for the
NOAA P-3 Tail Doppler Radar. It uses the navigation code from
[Airborne-Radar-QC](https://github.com/mmbell/Airborne-Radar-QC) (`readnetcdf_DBZ_VR`,
`cns_eldo_cai`), which is based on Georgis et al. (2000). The procedure follows the navigation correction guide from [navcorr_guide_doc.docx](https://github.com/NCAR/lrose-HawkEdit/blob/main/navcorr_guide_doc.docx). The scripts here
automate the command-line steps; the solo editing steps are still done by hand.

The method uses surface echoes. Pick a period of about 10 minutes in which the
aircraft flies straight and level, ideally in clear air where the surface shows up
clearly in reflectivity. Light rain, or flight over the ocean, is still usable. In
hurricane flights, outbound or inbound legs are usually good.

## Requirements

- **Airborne-Radar-QC**, navigation tools built in `~/git/Airborne-Radar-QC/navigation`.
  `readnetcdf_DBZ_VR` and `cns_eldo_cai` in this directory are symbolic links to them.
  On Apple Silicon with Homebrew they build with:

  ```bash
  cd ~/git/Airborne-Radar-QC/navigation
  make NETCDF=/opt/homebrew FFLAGS="-g -fallow-argument-mismatch -std=legacy" \
       CLIBS="-L/opt/homebrew/lib -lgeotiff -ltiff" CFLAGS="-g -I/opt/homebrew/include"
  ```

  To recreate the links on another machine:

  ```bash
  ln -s /path/to/Airborne-Radar-QC/navigation/readnetcdf_DBZ_VR .
  ln -s /path/to/Airborne-Radar-QC/navigation/cns_eldo_cai .
  ```

- **RadxConvert** (LROSE) on `PATH`.
- **ncdump** (netCDF) on `PATH`.
- **Python with numpy, netCDF4 and matplotlib** (cartopy optional, for coastlines), to
  find a period (`0_find_period.py`, run with `~/miniconda3/envs/noaa_tdr/bin/python`).
- **Python with matplotlib**, for the convergence plot (`plot_cfac.py`).
  `3_run_navcorr.sh` uses `$PYTHON` if set, else the first of `python3`, `python`
  and `~/miniconda3/envs/noaa_tdr/bin/python` that imports matplotlib; without one
  it skips the plot.
- **soloiv**, branch `fix/issue-25-editor-bugs` or later, to edit the CfRadial sweep
  files (see [Known issues](#known-issues)).
- **HawkEye** (LROSE), optional, to look at the candidate periods (step 0).

## Directory layout

```text
tdr_navcorr/
├── README.md
├── 0_find_period.py           # step 0: candidate periods of a flight (plot + config lines)
├── 1_prepare_swp.sh           # step 1: set up one period (case)
├── 2_prepare_step2.sh         # step 2/4: shell in fore/ or aft/ of a case for solo
├── 3_run_navcorr.sh           # step 3: one round of navigation correction
├── 4_select_cfac.sh           # step 5: choose and record the final cfac
├── list_cases.sh              # all cases and where each one stands
├── start_over.sh              # delete one case directory (asks first)
├── plot_cfac.py             # plot the cfac of all rounds (run by step 3)
├── lib/common.sh            # helpers sourced by the scripts
├── lib/shell/               # startup files of the step-2 shell (prompt)
├── configs/                 # one config per period (case name, time window, origin)
│   └── 20241008I1_example.sh
├── params/
│   ├── DATA_cns_template    # cns_eldo_cai settings (copied to DATA_cns_run)
│   ├── RadxConvert_cfradial.params
│   ├── RadxConvert_cfradial_cfac0.params
│   └── cfac.zero            # all-zero cfac, used in round 1
├── readnetcdf_DBZ_VR -> …   # links to Airborne-Radar-QC executables
├── cns_eldo_cai -> …
│
│   (working directories, not tracked by git)
├── periods/
│   └── 20241008H1/          # output of 0_find_period.py for one flight
└── cases/
    ├── 20241008I1_test/     # one directory per case (CASE in its config)
    │   ├── DATA_cns_run     # cns_eldo_cai input of this case
    │   ├── fore/            # CfRadial sweep files, fore (e.g. N43RF-TM) + cfac.fore
    │   ├── aft/             # CfRadial sweep files, aft  (e.g. N43RF-TS) + cfac.aft
    │   ├── swp/             # links to all sweep files in fore/ and aft/
    │   ├── cfradial/        # CfRadial files and ray text files (per round)
    │   ├── corrections/     # cns_eldo_cai output (per round)
    │   └── archive/         # results of every round
    └── 20241008H1/          # another case, worked on side by side
```

Each period is a *case*, named by `CASE` in its config, with its own directory
`cases/<case>/`. `1_prepare_swp.sh` creates it; the other scripts take the case name
as their first argument (`cases/<case>` also works, so tab completion can be used) and
write only in that case's directory. Several cases can therefore be worked on side by
side, for example two legs of a flight in two terminals, and the results of a case
stay in its `archive/` until you delete the case. In the rest of this README, paths
such as `fore/` or `archive/` are inside `cases/<case>/`.

`cns_eldo_cai` keeps the directory names read from `DATA_cns_run` in 60 characters, so
`DATA_cns_run` names them relative to the case directory (`./corrections`,
`./cfradial`) and `3_run_navcorr.sh` runs `cns_eldo_cai` there. Do not change them to
absolute paths.

The sweep files are CfRadial (CfRadial1), one file per sweep, and live in `fore/` and `aft/`,
where soloiv edits them. `swp/` holds symbolic links to them, so `3_run_navcorr.sh`
reads the edited files through `swp/`.

Why CfRadial1: soloiv (from branch `fix/issue-25-editor-bugs`) writes an edit back
to the same file, in the same format, keeping the georeference (AGL, winds) and the
correction factors. Older soloiv wrote a new file next to the original and dropped
the winds. Of the formats soloiv can write back, CfRadial1 is the one
`readnetcdf_DBZ_VR` reads and RadxConvert writes by default. DORADE is being phased
out of soloiv, and soloiv refuses a DORADE edit when Radx would re-pack a field.
libRadx reads CfRadial2 georeference times wrongly, which soloiv works around but
the RadxConvert step of `3_run_navcorr.sh` would not.
soloiv saves through a tmp file and a rename, which replaces a symbolic link by a
new file; this is why the files are in `fore/` and `aft/`, not behind links.

The NOAA P-3 TDR has two antennas: `N43RF-TM` points fore (tilt +20°) and `N43RF-TS`
points aft (tilt −20°) (`N42RF-TM`, `N42RF-TS` on N42RF). `cns_eldo_cai` tells them
apart from the sign of the tilt.

## Workflow

### 0. Find a period

`0_find_period.py` reads the whole-flight CfRadial sweep files of a flight (in
`cfrad/TM/` and `cfrad/TS/` of the flight directory), finds the 10-minute windows of straight and level
flight with a clear surface echo and little rain, and proposes up to five
non-overlapping candidates:

```bash
~/miniconda3/envs/noaa_tdr/bin/python 0_find_period.py \
    ~/git/noaa_tdr/data/raw/TDR/Milton/20241008H1      # -> periods/20241008H1/
```

It writes a plot of the flight with the candidates (`candidates.png`), a table with
the config lines of each candidate (`candidates.txt`), and the sweep file lists
`C<k>_fore.txt`, `C<k>_aft.txt`. The first run reads every sweep (about 15 s for 9000
sweeps with 14 processes) and caches what it needs; later runs take a few seconds. The candidates are a starting point:
look at their sweeps in HawkEye (`HawkEye -f $(cat periods/<flight>/C1_fore.txt)`) or
soloiv before choosing one. `--check "YYYY-MM-DD HH:MM:SS"` evaluates a window you
chose yourself. The criteria, options and the checks to do by eye are in
[Section 4 of the user guide](docs/user_guide.md#4-choose-a-calibration-period).

### 1. Set up a period

Copy the example config and set the time window and the approximate position of
the period (or paste the config lines of the candidate you chose in step 0):

```bash
cd ~/git/tdr_navcorr
cp configs/20241008I1_example.sh configs/<case>.sh
```

```bash:configs/20241008I1_example.sh
BASE_DIR="${HOME}/git/noaa_tdr"              # holds data/raw/TDR
CASE="20241008I1_example"                    # name of the case -> cases/<CASE>/
RAW_DIRS=(                                   # Sigmet RAW files
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TM"
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TS"
)
START_TIME="2024-10-08 09:18:00"             # UTC
END_TIME="2024-10-08 09:28:00"
LAT_ORIGIN="24.87"                           # approx. lat/lon of the period
LON_ORIGIN="-87.06"
```

Then run:

```bash
./1_prepare_swp.sh configs/<case>.sh
```

`CASE` names the case directory, so it must be one directory name (letters, digits,
`.`, `_`, `-`), and each period needs its own. For several legs of one flight, use
names such as `20241008H1_leg1`, `20241008H1_leg2`.

This script:

1. creates the case directory `cases/<CASE>/`,
2. selects the Sigmet RAW files whose file-name time falls in the window,
3. converts them to CfRadial sweep files (`RadxConvert -cfradial`), and moves the fore
   sweeps to `fore/` and the aft sweeps to `aft/`,
4. links all sweep files into `swp/`,
5. writes `DATA_cns_run` from `params/DATA_cns_template`, filling in the number
   of files, the date, the time window and the origin,
6. saves the config, the RadxConvert log and the versions of the tools in
   `archive/` (`config.sh`, `RadxConvert_swp.log`, `versions.txt`).

A window may cross 0 UTC. `cns_eldo_cai` takes the times as HHMMSS of the start
date and adds 240000 to rays after 0 UTC, so the stop time is written as
HHMMSS + 240000 (23:55:00–00:05:00 becomes `235500 240500`).

It refuses to run if the case is already set up (its `swp/`, `fore/`, `aft/` or
`archive/` is not empty); see [Several cases](#several-cases).

Check `cases/<case>/DATA_cns_run` before going on. The retrieval switches and weights come from
the template and follow the guide; edit them here if this period needs something
different.

### 2. Initial correction in solo

Do this for both `fore/` and `aft/`. Set up the shell with:

```bash
./2_prepare_step2.sh <case> fore   # cd cases/<case>/fore; export CFAC_FILES="N43RF-TM > cfac.fore"
./2_prepare_step2.sh <case> aft    # cd cases/<case>/aft;  export CFAC_FILES="N43RF-TS > cfac.aft"
```

The radar name in `CFAC_FILES` (`N43RF-TM` above) is taken from the sweep file names
in `fore/` or `aft/` (`cfrad.<start>_to_<end>_<radar>_<scan>.nc`), so the same
script works for N42RF and N43RF flights.

A script cannot change the directory or the environment of the shell that runs it,
so `2_prepare_step2.sh` opens a new shell in `cases/<case>/fore/` or `aft/` with
`CFAC_FILES` exported, and prints the commands below. The prompt of that shell starts
with `[navcorr <case> fore]` (or `aft`), so that the shells of different cases are not
mixed up. In zsh, the script points `ZDOTDIR` to a directory of its own in `$TMPDIR`
whose startup files read yours and then add the tag (`lib/shell/zshenv`,
`lib/shell/zshrc`); in bash it uses `--rcfile lib/shell/bashrc`. `CFAC_FILES` names
`cfac.fore` relative to the directory, so each case's shell applies that case's cfac.
Start solo from that shell, open the sweeps, and run these commands on all sweeps
("First Sweep" to "Last Sweep"):

```text
copy VEL to VG
remove-aircraft-motion in VG
copy VG to VR
copy WIDTH to SW
copy SQI to NCP
```

When you are done, type `exit`. `CFAC_FILES` goes away with that shell, and you are
back in the directory you started from. Then do the same for the other radar. The
script refuses to run inside a step-2 shell (`NAVCORR_CASE` set), so that shells are
not nested.

In round 1, `fore/cfac.fore` and `aft/cfac.aft` do not exist yet (`3_run_navcorr.sh`
writes them). soloiv stops with `Unable to open cfac.fore` if `CFAC_FILES` names a
missing file, so the script leaves `CFAC_FILES` unset when the cfac file is not there
(and unsets any value left in your shell).

From round 2 on, check that soloiv prints `Opening cfac file: cfac.fore` (or
`cfac.aft`) when it reads the sweeps. soloiv applies a cfac only if the radar name in
`CFAC_FILES` is part of the first 8 characters of the file's `instrument_name`; if it
is not, soloiv applies no cfac **and prints nothing**. Without that line, quit solo
and check the radar name.

`VR` must be ground-relative (aircraft motion removed). The navigation code reads
the fields `DBZ`, `VR`, `SW` and `NCP`.

### 3. Run one round of navigation correction

```bash
./3_run_navcorr.sh <case>
```

This script works in `cases/<case>/` and takes `cns_eldo_cai`, `readnetcdf_DBZ_VR`,
`params/` and `plot_cfac.py` from the tdr_navcorr directory. It:

1. converts `swp/` to CfRadial in `cfradial/`, writing the cfac applied in soloiv
   for this round (the sum of the previous rounds, zero in round 1) to the
   `*_correction` variables, fore and aft separately,
   and checks that every file holds `DBZ`, `VR`, `SW` and `NCP`,
2. runs `readnetcdf_DBZ_VR` to write the ray text files `cfradial/N.txt`, and checks
   that it wrote one non-empty text file per CfRadial file (it exits with status 0
   even when it stops at an error),
3. updates the number of files (line 3) in `DATA_cns_run`,
4. runs `cns_eldo_cai DATA_cns_run`, which writes `corrections/cfac.fore` and
   `corrections/cfac.aft`,
5. saves the round in `archive/`, with the sign of `drift_corr` flipped for soloiv
   (see [Sign of the drift correction](#sign-of-the-drift-correction)), sums all rounds so far into
   `archive/cfac.foreN_total_m` and `archive/cfac.aftN_total_m`, and writes the same sums
   for soloiv, with the altitude terms in km, to `fore/cfac.fore` and `aft/cfac.aft`
   (see [Units of the altitude corrections](#units-of-the-altitude-corrections)).
   The rest of `corrections/` (`CORNAV_E_*`, `SIS_E_*`, `SURF_E_*`, the cfac files as
   `cns_eldo_cai` wrote them, the RadxConvert log) goes to `archive/correctionsN/`,
   and the versions of the tools are appended to `archive/versions.txt`,
6. runs `plot_cfac.py` to plot the corrections of every round so far
   (`archive/cfac.foreN`, top; `archive/cfac.aftN`, bottom) to
   `archive/cfac_convergence.png` and opens it, to check that they converge to zero.
   The title starts with the case name.
   Below them, one panel per parameter shows the cumulative cfac after each round
   (`archive/cfac.*N_total_m`, fore and aft together), to check that the sums settle.

  Example plot:
  ![alt text](image-1.png)

It also prints the corrections of this round for fore and aft.
Below is an example of an output of `3_run_navcorr.sh`:

```text
Case 20241008I1_test, round 10 corrections (cases/20241008I1_test/archive/cfac.*10):
  fore: azimuth_corr           =   0.000 aft: azimuth_corr           =   0.000
  fore: elevation_corr         =   0.000 aft: elevation_corr         =   0.000
  fore: range_delay_corr       =   3.437 aft: range_delay_corr       =   3.436
  fore: longitude_corr         =   0.000 aft: longitude_corr         =   0.000
  fore: latitude_corr          =   0.000 aft: latitude_corr          =   0.000
  fore: pressure_alt_corr      =   2.550 aft: pressure_alt_corr      =   2.550
  fore: radar_alt_corr         =   0.000 aft: radar_alt_corr         =   0.000
  fore: ew_gndspd_corr         =   0.000 aft: ew_gndspd_corr         =   0.000
  fore: ns_gndspd_corr         =   0.000 aft: ns_gndspd_corr         =   0.000
  fore: vert_vel_corr          =   0.000 aft: vert_vel_corr          =   0.000
  fore: heading_corr           =   0.000 aft: heading_corr           =   0.000
  fore: roll_corr              =   0.000 aft: roll_corr              =   0.000
  fore: pitch_corr             =  -0.004 aft: pitch_corr             =  -0.004
  fore: drift_corr             =   0.000 aft: drift_corr             =   0.000
  fore: rot_angle_corr         =  -0.001 aft: rot_angle_corr         =  -0.004
  fore: tilt_corr              =   0.003 aft: tilt_corr              =   0.003

Cumulative cfac (in cases/20241008I1_test/):
  archive/cfac.fore10_total_m, archive/cfac.aft10_total_m (m);
  for soloiv (altitude terms in km): fore/cfac.fore, aft/cfac.aft.
```

### 4. Apply the corrections in solo and repeat

Apply the cumulative cfac files in solo, then re-run the step 2 commands that
rebuild `VR`. For the fore sweeps:

```bash
./2_prepare_step2.sh <case> fore
# start solo from the new shell; it should print "Opening cfac file: cfac.fore"
```

```text
copy VEL to VG
remove-aircraft-motion in VG
copy VG to VR
```

Type `exit`, then do the same for the aft sweeps:

```bash
./2_prepare_step2.sh <case> aft
# start solo from the new shell; it should print "Opening cfac file: cfac.aft"
```

The script exports the right cfac file for each directory (`cfac.fore` in `fore/`,
`cfac.aft` in `aft/`). Type `exit` when you are done, so that `CFAC_FILES` is not
left set: otherwise solo looks for the cfac file wherever it is started.

Then go back to step 3 (`./3_run_navcorr.sh <case>`). The corrections should get
smaller each round. **Stop when they are close to zero.**

### 5. Choose the final cfac

The corrections of round K are the errors that `cns_eldo_cai` still finds with the
cfac applied in solo before that round, the sum of rounds 1…K−1. As the guide
describes, adopt the cfac whose corrections came out closest to zero. This is not
always the last sum: the latest `fore/cfac.fore` and `aft/cfac.aft` have not been
tested by a round yet.

```bash
./4_select_cfac.sh <case>            # table of all rounds
./4_select_cfac.sh <case> 9 "smallest corrections; round 10 agrees"
```

Without an argument the script prints one row per round: the largest correction of
fore and aft (angles in deg, range delay and altitude in m), and the spread of the
surface height and surface Doppler misfits that `cns_eldo_cai` found with the
applied cfac (`dZ_surf`, `VDOP_surf` in `archive/cns_eldo_caiK.log`). `*` marks the
smallest value in each column; the choice is yours. With a round K, it writes the
cfac tested in round K, in DORADE units (altitude terms in km), to
`archive/selected/cfac.fore` and `archive/selected/cfac.aft`, and records the round,
the reason, the date and the table in `archive/selected/selection.txt` (one line per
choice in `archive/selected/history.txt`). Apply `archive/selected/cfac.*` to the rest
of the flight.

To adopt the latest sum, apply it in solo and run `./3_run_navcorr.sh <case>` once
more, so that it is tested as the next round.

## Iterations and cumulative cfac

Each round of `cns_eldo_cai` gives a *residual* correction relative to the cfac
that was applied in solo before that round. As the guide describes, the cfac to
apply in the next round is the sum of the residuals of all rounds so far.
`3_run_navcorr.sh` does this addition (all paths in `cases/<case>/`):

| File | Content |
|---|---|
| `archive/cfac.foreN`, `archive/cfac.aftN` | residual from round N (as written by `cns_eldo_cai`, except `drift_corr`, whose sign is flipped) |
| `archive/cfac.foreN_total_m`, `archive/cfac.aftN_total_m` | sum of rounds 1…N, in `cns_eldo_cai` units (**altitude terms in m**); written to the `*_correction` variables in round N+1. Do not give these to soloiv |
| `fore/cfac.fore`, `aft/cfac.aft` | the latest `_total_m` with the altitude terms in **km**; export these to soloiv |
| `archive/selected/cfac.fore`, `archive/selected/cfac.aft` | the final cfac chosen with `4_select_cfac.sh` (km), with `selection.txt` |
| `archive/DATA_cns_runN`, `archive/cns_eldo_caiN.log` | input and log of round N |
| `archive/correctionsN/` | the other output of round N (`CORNAV_E_*`, `SIS_E_*`, `SURF_E_*`, …) |
| `archive/config.sh`, `archive/RadxConvert_swp.log` | config and RadxConvert log of `1_prepare_swp.sh` |
| `archive/versions.txt` | commits of tdr_navcorr, soloiv and Airborne-Radar-QC and the RadxConvert path, at step 1 and at each round |

The sum is only correct if the sweeps were re-edited in solo with the previous
cfac before each round. To guard against double counting, `3_run_navcorr.sh` stops
unless every sweep file in `fore/` and in `aft/` has changed since the previous round,
and lists the files that have not (re-editing only one radar would add the same
correction to the other radar's total twice). Use
`./3_run_navcorr.sh <case> --force` to skip this check, for example after changing
only `DATA_cns_run`. Note that a forced re-run is still added to the total. If that is
not what you want, delete the last round's files from `archive/` first. The sums
start from the previous round's `_total_m` in `archive/`, and the next run rewrites
`fore/cfac.fore` and `aft/cfac.aft`.

### Units of the altitude corrections

In the DORADE correction block, `pressure_alt_corr` and `radar_alt_corr` are in km,
and soloiv (like solo and Radx) reads them so. `cns_eldo_cai` writes
`pressure_alt_corr` in m (`range_delay_corr` is in m in both). `3_run_navcorr.sh`
therefore keeps the sums in m in `archive/`, and divides the two altitude terms
by 1000 for `fore/cfac.fore` and `aft/cfac.aft`. The two kinds look the same, and
mixing them up shifts the altitude correction by a factor of 1000, so the files in
m end in `_m` (`archive/cfac.*N_total_m`); files without it that you give to soloiv
are in km. (Older runs named the sums `cfac.*N_total`; `3_run_navcorr.sh` and
`4_select_cfac.sh` rename them.)

The m values are also what step 1 needs: RadxConvert copies a cfac value to the
`*_correction` variable without converting it, and labels it in meters (although
Radx treats it as km internally), and `readnetcdf_DBZ_VR` reads it as meters.

### Sign of the drift correction

`cns_eldo_cai` solves for a heading error (`D_HEADING` in its log) and writes it as
`drift_corr`. The two programs turn different things with it:

- In `cns_eldo_cai`, the heading error turns the beam, and the aircraft velocity
  (`ew_velocity`, `ns_velocity`) stays fixed.
- In soloiv, `drift_corr` turns the track (heading + drift), and the beam stays
  fixed. remove-aircraft-motion takes the aircraft velocity on the beam from the
  tilt relative to the track (`dd_ac_vel`).

So the same angle changes the aircraft motion removed from `VR` by the same amount,
with the opposite sign. With `VDOP = 2` (`VG` copied to `VR`), each round of
`cns_eldo_cai` then sees the drift applied in soloiv as a heading error of the same
sign. Written as is, the drift correction doubled every round
(0.040, 0.075, 0.149, 0.295, 0.588, 1.171 deg in the first period).
`3_run_navcorr.sh` therefore flips the sign of `drift_corr` when it copies a round
to `archive/`. `corrections/cfac.*` keep the values as `cns_eldo_cai` wrote them.
Pitch, rotation and tilt corrections have the same sign in both programs.

### Versions of the tools

Each run of `1_prepare_swp.sh` and `3_run_navcorr.sh` appends to `archive/versions.txt`
the commit and branch of tdr_navcorr, soloiv and Airborne-Radar-QC (with "uncommitted
changes" if the checkout has any) and the path of RadxConvert (with Homebrew it holds
the LROSE version, e.g. `.../lrose-core/core-20261006/bin/RadxConvert`). soloiv is
looked up in `~/git/soloiv`; set `SOLOIV_DIR` if it is elsewhere. This records the
soloiv checkout when the round runs, which is the one used for the solo step unless it
was rebuilt in between. A commit with uncommitted changes cannot be rebuilt exactly,
so commit the tools before a run whose results you will publish.

## Several cases

A new period does not touch the cases already there: give its config its own `CASE`
and run step 1.

```bash
cp configs/20241008I1_example.sh configs/20241008H1.sh   # set CASE, RAW_DIRS, window, origin
./1_prepare_swp.sh configs/20241008H1.sh
./list_cases.sh
```

```text
case                   window (UTC)                   rounds final  next
20241008H1             2024-10-08 …                        0     -  soloiv: fore aft
20241008I1_test        2024-10-08 09:18:00-09:28:00       10     -  soloiv: fore aft
```

`list_cases.sh` prints, for each case, the time window of its config, the number of
rounds, the round adopted with `4_select_cfac.sh`, and what is next: `soloiv: fore aft`
lists the radars whose sweep files have not all changed since step 1 or the last round
(the same test as `3_run_navcorr.sh`), and `3_run_navcorr` means both have.

The scripts of different cases can run at the same time: each one writes only in its
own case directory. Do not run two scripts on the *same* case at once.

To redo a case from the start, delete it and set it up again:

```bash
cp -R cases/<case>/archive path/to/results/<case>   # if you need the rounds elsewhere
./start_over.sh <case>
./1_prepare_swp.sh configs/<case>.sh
```

`start_over.sh <case>` deletes `cases/<case>/` and nothing else, wherever you run it
from. It lists what it will delete, says how many rounds `archive/` holds and whether a
final cfac has been selected, and deletes only if you type `yes`.

### Moving a period of the old layout into a case

Before `cases/`, the working directories (`swp/`, `fore/`, `aft/`, `archive/`,
`cfradial/`, `corrections/`, `DATA_cns_run`) were in the tdr_navcorr directory
itself. The scripts warn if they are still there, and print the commands to move them
into a case directory:

```bash
mkdir -p cases/<case>
mv swp fore aft archive cfradial corrections DATA_cns_run cases/<case>/
```

Use `mv`, not `cp`: `3_run_navcorr.sh` compares the times of the sweep files with the
last round, and `cp` (without `-p`) changes them. The links in `swp/` are relative
(`../fore/…`), so they move with the files. The next `./3_run_navcorr.sh <case>`
continues with the next round.

## Parameters

- `params/DATA_cns_template`: settings for `cns_eldo_cai`. Values follow the guide:
  `VDOP = 2`, retrieval of tilt, rotation, pitch/heading and range delay for both
  antennas, retrieval of `dZ_acft` only among the position terms, no `dVH_acft`
  retrieval, all initial guesses 0. The placeholders `NUMFILES`, `DD MM YYYY`,
  `HHMMSS_START HHMMSS_STOP` and `LAT_ORIGIN LON_ORIGIN` are filled in by
  `1_prepare_swp.sh`. The surface height is a constant 0 km (no DTM), which suits
  flights over the ocean.
- `params/RadxConvert_cfradial.params`: swp → CfRadial, written directly to
  `cfradial/` (no date subdirectory).
- `params/RadxConvert_cfradial_cfac0.params`: same, but also reads a cfac file
  (`params/cfac.zero` as written). `3_run_navcorr.sh` copies it to
  `cases/<case>/corrections/RadxConvert.params` with the (absolute) path set to the
  cfac of the round
  (`params/cfac.zero` in round 1, `archive/cfac.foreN_total_m` /
  `archive/cfac.aftN_total_m` of the previous round after that). RadxConvert writes
  the values unchanged (m, deg) to the `*_correction` variables, which
  `readnetcdf_DBZ_VR` needs and `cns_eldo_cai` applies to the aircraft attitude
  and position. The sweep files themselves carry no correction factors.

## Known issues

- **Older soloiv.** Before branch `fix/issue-25-editor-bugs`, soloiv saved an edit as
  a new file next to the original, did not apply `CFAC_FILES`, and dropped the wind
  variables, so `readnetcdf_DBZ_VR` stopped at `No variable named eastward_wind
  found.` Rebuild soloiv from that branch or later.
- **The applied cfac is not stored in the sweep files.** soloiv applies `CFAC_FILES`
  when it computes `VR`, but writes the file's own correction factors back
  unchanged (zero here). `3_run_navcorr.sh` therefore writes the cfac of the round
  to the `*_correction` variables itself (see [Parameters](#parameters)). This
  assumes the sweeps were edited with `fore/cfac.fore` and `aft/cfac.aft` as left by
  the previous round.
- **`readnetcdf_DBZ_VR` exits with status 0 on errors.** `3_run_navcorr.sh` checks
  instead that it wrote one text file per CfRadial file. If not, see
  `cases/<case>/cfradial/readnetcdf.log`.
- **radarqc cannot replace solo yet.** Airborne-Radar-QC's Ruby interface
  (`radarqc`) has `setNavigationCorrections` and `removeAircraftMotion`, but its
  DORADE reader fails on Radx-written DORADE ("Seek Error").
- **File selection relies on the Sigmet file name.** `1_prepare_swp.sh` reads the
  time from names like `3TM241008091844.RAW8KRZ` (2024-10-08 09:18:44 UTC).
  RadxConvert's archive mode cannot select these files by time.

## Troubleshooting

| Message | Cause / fix |
|---|---|
| `Error: no CfRadial sweep files in <flight>/cfrad/TM or TS` | `0_find_period.py` needs the whole flight as CfRadial. Convert the Sigmet RAW files first (the message gives the command). |
| `No window meets all criteria` | `0_find_period.py` found no window that passes every condition. Use `--check` on a window to see which limit fails, and relax it. |
| `Error: K field(s) missing in the sweep files:` | The solo step (step 2) has not been done on the files listed (all sweeps of both radars). |
| `Error: readnetcdf_DBZ_VR wrote K of M text files` | See `cases/<case>/cfradial/readnetcdf.log`. The program stops at the first missing variable it needs. |
| `Error: K of M sweep files in cases/<case>/fore/ (aft/) not changed since round N:` | The cfac of the previous round was not applied in solo to all sweeps of that radar. Apply it (`./2_prepare_step2.sh <case> fore` or `aft`), or use `--force`. |
| `Error: case <case> is already set up` | `CASE` of the config names a case that exists. Give a new period its own `CASE`, or delete the case first (`./start_over.sh <case>`). See [Several cases](#several-cases). |
| `Error: no case '<case>'` | No directory `cases/<case>/`. The message lists the cases there are; `./list_cases.sh` too. |
| `Error: this is already the step-2 shell of …` | `2_prepare_step2.sh` was run inside a step-2 shell. Type `exit` first. |
| `Warning: … holds working directories of the old layout` | See [Moving a period of the old layout into a case](#moving-a-period-of-the-old-layout-into-a-case). |
| `Error: cannot get one radar name from the sweep file names` | `fore/` or `aft/` holds files of more than one radar, or names not in the form `cfrad.<start>_to_<end>_<radar>_<scan>.nc`. |
| `cns_eldo_cai failed` | See `cases/<case>/corrections/cns_eldo_cai.log`. Check the date, time window and origin in `cases/<case>/DATA_cns_run`. |

## Reference

Georgis, J.-F., F. Roux, and P. H. Hildebrand, 2000: Observation of precipitating
systems over complex orography with meteorological Doppler radars: A feasibility
study. *Meteor. Atmos. Phys.*, **72**, 185–202.
