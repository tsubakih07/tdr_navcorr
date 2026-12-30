# Applying the final cfac to a flight: apply_cfac_all.sh

Last updated December 29, 2026.

[Step 5 of the user guide](user_guide.md#step-5-choose-the-final-cfac) ends with the final cfac
of a calibration leg, `cases/<case>/archive/selected/cfac.fore` and `cfac.aft`. That cfac then
has to be applied in soloiv to the sweeps it is meant for: the rest of the flight, or one pass of
it. `apply_cfac_all.sh` prepares this edit for one directory of sweep files and keeps a record of
it. It is the counterpart, outside the case directories, of `2_prepare_solo_edit.sh`:

1. it checks the sweep files and the cfac file;
2. it copies the cfac into the directory as `cfac.fore` or `cfac.aft`;
3. it records the cfac (path, checksum, values) in `cfac_applied.log` in that directory;
4. it opens a shell there with `CFAC_FILES` set, from which you run soloiv;
5. after you type `exit`, it checks that every sweep file was rewritten and records the result.

soloiv stores the cfac values in the sweep files it writes, in the `*_correction` variables, but
not which file they came from. Versions before commit `c14bcbb` (December 29, 2026) store nothing
([user guide, Section 7.1](user_guide.md#71-what-soloiv-stores-in-the-sweep-files)). The log
records the source and checksum of the cfac as well, and for sweeps edited with an older soloiv
it is the only record of which cfac went into `VG` and `VR`.

## Contents

1. [Usage](#1-usage)
2. [Prepare the sweep directory](#2-prepare-the-sweep-directory)
3. [Step by step](#3-step-by-step)
4. [What the script checks](#4-what-the-script-checks)
5. [Files it writes](#5-files-it-writes)
6. [Running it again](#6-running-it-again)
7. [Checking later: --check](#7-checking-later---check)
8. [What the check cannot tell](#8-what-the-check-cannot-tell)
9. [Messages](#9-messages)
10. [Using the script on its own](#10-using-the-script-on-its-own)

## 1. Usage

```bash
cd ~/git/tdr_navcorr
./apply_cfac_all.sh <sweep_dir> [<cfac_file>]   # open the soloiv shell
./apply_cfac_all.sh --check <sweep_dir>         # were all sweeps edited?
```

| Argument | Meaning |
|---|---|
| `<sweep_dir>` | Directory of the CfRadial sweep files (`cfrad.*.nc`) of one antenna: fore (`N43RF-TM`) or aft (`N43RF-TS`). Only the files directly in it count, not those in subdirectories. |
| `<cfac_file>` | The cfac to apply, in soloiv units (altitude terms in km): usually `cases/<case>/archive/selected/cfac.fore` or `cfac.aft`, written by `4_select_cfac.sh`. Optional: without it, the script uses the `cfac.fore` (or `cfac.aft`) that is already in `<sweep_dir>`, for example the copy left there by an earlier run ([Section 6](#6-running-it-again)). |

Run the script once for the fore directory and once for the aft directory, each with its own
cfac. For flight 20241008I1 with the cfac of case `20241008I1_C1` (the sweep directories are an
example):

```bash
./apply_cfac_all.sh data/processed/navcorred/20241008I1/fore \
    cases/20241008I1_C1/archive/selected/cfac.fore
# in the shell it opens: start soloiv, check "Opening cfac file: cfac.fore",
# run the 5 Editor commands on all sweeps, close soloiv, exit

./apply_cfac_all.sh data/processed/navcorred/20241008I1/aft \
    cases/20241008I1_C1/archive/selected/cfac.aft
# the same for aft
```

The exit status is 0 when every sweep file was rewritten, and 1 after an error or when some were
not.

The script is a single file and needs nothing else from tdr_navcorr, so it can also be copied and
run elsewhere ([Section 10](#10-using-the-script-on-its-own)).

## 2. Prepare the sweep directory

Before the first run, put the sweep files to be corrected in a directory of their own, one for
each antenna:

- **One antenna.** The file names have the form `cfrad.<start>_to_<end>_<radar>_<scan>.nc`, and
  all must give the same `<radar>`. A name ending in `-TM` makes the directory fore, `-TS` aft.
- **Files, not links.** soloiv saves through a temporary file and a rename, which replaces a
  symbolic link by a new file and leaves the original unedited
  ([design notes](design_notes.md#sweep-files-cfradial1-in-fore-and-aft)). Copy the files; the
  script refuses links.
- **Directly in the directory.** Files in subdirectories are neither counted nor checked.
- **Outside `cases/`.** Inside a case directory, use `2_prepare_solo_edit.sh`.
- **The fields the Editor commands read**: `VEL`, `WIDTH` and `SQI`. RadxConvert writes them with
  `-field DBZ -field VEL -field WIDTH -field SQI`
  ([user guide, Section 4.1](user_guide.md#41-find-candidates-with-0_find_periodpy)). The script
  does not check the fields.

Run the script from an ordinary terminal, not from a shell that `2_prepare_solo_edit.sh` or this
script opened.

## 3. Step by step

1. Run `./apply_cfac_all.sh <sweep_dir> <cfac_file>`. After the checks
   ([Section 4](#4-what-the-script-checks)) it copies the cfac to `<sweep_dir>/cfac.fore` (or
   `cfac.aft`), writes the start of the session to `cfac_applied.log`, and prints:

   ```text
   Apply the final cfac to all sweeps in soloiv

       directory:  .../20241008I1/fore
       radar:      N43RF-TM (fore), 1 sweep files
       cfac:       cfac.fore  (from .../tdr_navcorr/cases/20241008I1_C1/archive/selected/cfac.fore)
       CFAC_FILES="N43RF-TM > cfac.fore"
       log:        cfac_applied.log

   1. start soloiv from this shell (prompt starts with [navcorr fore fore])
   ...
   ```

2. It then opens a new shell in `<sweep_dir>` with `CFAC_FILES` exported. Run from tdr_navcorr,
   in zsh and bash, the prompt starts with `[navcorr <directory name> fore]` (or `aft`), where
   `<directory name>` is the last part of `<sweep_dir>`: `[navcorr fore fore]` for a directory
   named `fore`. The shell works as in step 2 of a case
   ([design notes](design_notes.md#the-step-2-shell)). In other shells, and when the script runs
   on its own ([Section 10](#10-using-the-script-on-its-own)), the prompt stays as it is and the
   script prints `(the prompt is not changed; this shell has CFAC_FILES set. ...)`.
3. Start soloiv from that shell and open the sweeps. It must print

   ```text
   Opening cfac file: cfac.fore
   ```

   If it does not, the cfac is **not** applied: quit soloiv and check the radar name
   ([Section 9](#9-messages)).
4. Right-click, choose **Editor**, and paste these commands into **Commands For Each Ray**. Click
   **First Sweep** and **Last Sweep**, then **OK Do It!** (as in
   [Step 2 of the user guide](user_guide.md#step-2-rebuild-vr-in-soloiv-round-1), Figures 1
   and 2):

   ```text
   copy VEL to VG
   remove-aircraft-motion in VG
   copy VG to VR
   copy WIDTH to SW
   copy SQI to NCP
   ```

   These are the five commands of round 1 of a case. The first three rebuild `VG` and `VR` from
   `VEL` with the cfac applied.
5. Close soloiv and type `exit`. The script checks that every sweep file in `<sweep_dir>` has
   changed since the session started, prints the result and appends it to the log:

   ```text
   OK: all 1 sweep files rewritten since 2026-12-12T00:49:25Z.
   Recorded in .../20241008I1/fore/cfac_applied.log
   ```

   If some files have not changed, it lists the first three, says `NOT DONE`, and exits with
   status 1. Run it again and edit all sweeps ([Section 6](#6-running-it-again)).
6. Do the same for the aft directory with the aft cfac.

## 4. What the script checks

Before it copies anything or opens the shell, the script stops with an error
([Section 9](#9-messages)) unless:

| Check | Why |
|---|---|
| `<sweep_dir>` holds at least one `cfrad.*.nc` | – |
| All sweep files give one radar name, ending in `-TM` or `-TS` | The name decides fore or aft and goes into `CFAC_FILES`. |
| No sweep file is a symbolic link | soloiv would replace the link and leave the original unedited. |
| `<sweep_dir>` is not inside `cases/` | Cases have their own script, `2_prepare_solo_edit.sh`. |
| The cfac file name does not end in `_m` | Files ending in `_m` hold the altitude terms in m; soloiv reads km ([design notes](design_notes.md#altitude-terms-in-m-and-km)). |
| The cfac file holds the 16 terms of the DORADE correction block, each once, each a number, and nothing else | soloiv needs all of them. |
| `pressure_alt_corr` and `radar_alt_corr` are within ±1 | A larger value is most likely in metres. |
| The cfac file name does not name only the other antenna (for example `cfac.aft` for fore sweeps) | Catches a fore/aft mix-up. |
| A `cfac.fore` (or `cfac.aft`) already in `<sweep_dir>` is identical to `<cfac_file>` | A different one may already have been applied; the script does not overwrite it. |

`CFAC_FILES` names the radar by the first 8 characters of its name (soloiv compares only these
with the file's `instrument_name`), and the cfac by its name relative to `<sweep_dir>`
(`CFAC_FILES="N43RF-TM > cfac.fore"`).

## 5. Files it writes

All in `<sweep_dir>`:

| File | Content |
|---|---|
| `cfac.fore` or `cfac.aft` | Copy of the cfac; `CFAC_FILES` names it. |
| `cfac_applied.log` | One entry per run: start, directory, radar and number of sweeps, cfac source and checksum, `CFAC_FILES`, the selection (when the cfac comes from `archive/selected/`), the values, then the end and the result of the check. |
| `.cfac_apply_started` | UTC start time of the latest run; the reference for the check. |

Keep `cfac_applied.log` with the sweep files. An entry, from a test on one fore sweep of flight
20241008I1 (paths shortened):

```text
============================================================
Session started: 2026-12-12T00:49:25Z by <user> on <host>
Directory:   .../20241008I1/fore
Radar:       N43RF-TM (fore), 1 sweep files
cfac source: .../tdr_navcorr/cases/20241008I1_C1/archive/selected/cfac.fore
cfac copied: .../20241008I1/fore/cfac.fore (sha256 db6cb1a49cd9...)
CFAC_FILES="N43RF-TM > cfac.fore"
Selection:   round 4: sum of rounds 1-3 (archive/cfac.*3_total_m) [20241008I1_C1]
Values:
    azimuth_corr           =    0.000
    elevation_corr         =    0.000
    range_delay_corr       = -159.166
    longitude_corr         =    0.000
    latitude_corr          =    0.000
    pressure_alt_corr      =  -0.099054
    radar_alt_corr         =   0.000000
    ew_gndspd_corr         =    0.000
    ns_gndspd_corr         =    0.000
    vert_vel_corr          =    0.000
    heading_corr           =    0.000
    roll_corr              =    0.000
    pitch_corr             =   -0.057
    drift_corr             =    0.198
    rot_angle_corr         =    0.149
    tilt_corr              =    0.030
Session ended: 2026-12-12T00:49:26Z (shell exit status 0)
OK: all 1 sweep files rewritten since 2026-12-12T00:49:25Z.
```

The `Selection` line comes from `selection.txt` next to the cfac file: the round adopted with
`4_select_cfac.sh` and, in brackets, the case.

## 6. Running it again

**The same cfac**, for example after `NOT DONE`: run

```bash
./apply_cfac_all.sh <sweep_dir>
```

Without `<cfac_file>`, the script uses the `cfac.fore` (or `cfac.aft`) in `<sweep_dir>` and says
so (`No <cfac_file> given: using cfac.fore in ...`); the log notes `(already in the directory; no
<cfac_file> given)` after the source. Giving the same `<cfac_file>` again works as well. Only
`cfac.fore` and `cfac.aft` are picked up: if `<sweep_dir>` holds only a cfac under another name,
such as `cfac_43.fore`, the script lists it and asks for it as `<cfac_file>`.

Each run starts a new session, and its check counts only the sweeps rewritten after that start.
So edit all sweeps again, First Sweep to Last Sweep. This does no harm: the commands rebuild `VG`
from `VEL`, which they do not change, so the same cfac gives the same `VG` and `VR` and is not
applied twice.

**A different cfac**: the script refuses while `<sweep_dir>/cfac.fore` differs from the new
`<cfac_file>`. Move the old one away first (for example to `cfac.fore.old`) and run the script
with the new cfac. The earlier sessions stay in the log, and the new commands replace `VG` and
`VR` made with the old cfac.

## 7. Checking later: --check

```bash
./apply_cfac_all.sh --check <sweep_dir>
```

This prints the result of the check for the latest run, `OK: ...` (exit status 0) or
`NOT DONE: ...` (exit status 1), and writes nothing. In a directory where the script has never
run, it says `No apply session recorded in <sweep_dir> (no .cfac_apply_started)`.

## 8. What the check cannot tell

The check compares modification times only. It shows that every sweep file was written after the
session started, not that soloiv applied the cfac:

- soloiv does not read the cfac, and says nothing, when the radar name in `CFAC_FILES` does not
  match the files, or when it is started outside the shell the script opens. It then uses the
  corrections stored in the sweep files: none, or those of an earlier edit. The files are still
  rewritten, and the check says `OK`. `Opening cfac file: cfac.fore` in soloiv shows that the cfac
  was read. Afterwards, compare the `*_correction` variables of a sweep file with the cfac
  ([user guide, Section 7.1](user_guide.md#71-what-soloiv-stores-in-the-sweep-files) has the
  command).
- Anything else that changes the files after the start also counts as a rewrite.
- The fields are not checked.

`--check` reports on the latest run only; earlier runs are in `cfac_applied.log`.

## 9. Messages

| Message | Cause and fix |
|---|---|
| `Usage: ./apply_cfac_all.sh <sweep_dir> [<cfac_file>]` | Wrong number of arguments. |
| `Error: this is already a navcorr shell (...)` | The script was run inside a shell opened by this script or by `2_prepare_solo_edit.sh`. Type `exit` first. |
| `Error: <sweep_dir> is not a directory.` | Check the path. |
| `Error: <sweep_dir> is in a case directory; use ./2_prepare_solo_edit.sh there.` | Cases have their own script. |
| `Error: no sweep files (cfrad.*.nc) in <sweep_dir>.` | Wrong directory, or the files are in subdirectories. |
| `Error: cannot get one radar name from the sweep file names in <sweep_dir>/.` | The directory holds files of more than one radar (fore and aft together, for example), or names not in the form `cfrad.<start>_to_<end>_<radar>_<scan>.nc`. |
| `Error: radar <radar> is neither fore (-TM) nor aft (-TS).` | The radar name does not end in `-TM` or `-TS`. |
| `Error: K of the sweep files in <sweep_dir> are symbolic links.` | Copy the files instead ([Section 2](#2-prepare-the-sweep-directory)). |
| `Error: cfac file <cfac_file> not found.` | Check the path. |
| `Error: no <cfac_file> given and no cfac.fore in <sweep_dir>.` | Give the cfac as the second argument. The cfac files found there, if any, are listed. |
| `Error: <cfac_file> ends in _m: its altitude terms are in m.` | Give the km version, `archive/selected/cfac.fore` (or `aft`) from `4_select_cfac.sh`. |
| `Error: <cfac_file> is not a cfac file for soloiv:` | Followed by what is wrong: `missing`, `twice`, `unknown line`, `not a number`, or an altitude term `over 1 km, looks like metres`. |
| `Error: the sweeps in <sweep_dir> are fore (...), but the cfac file is named ...` | Give the cfac of the same antenna. |
| `Error: <sweep_dir>/cfac.fore exists and differs from <cfac_file>.` | Another cfac was copied there before; see `cfac_applied.log`. To apply the new one, move the old file away ([Section 6](#6-running-it-again)). |
| `Error: <dir> is not a directory of yours; remove it.` (zsh, in tdr_navcorr) | The directory for the shell's startup files in `$TMPDIR` belongs to someone else or is a link. Remove it. |
| `NOT DONE: K of N sweep files not rewritten since <time>:` | Not all sweeps were edited. Run the script again and edit First Sweep to Last Sweep. |
| soloiv does not print `Opening cfac file` | The radar name in `CFAC_FILES` does not match the files, so the cfac was not applied; soloiv uses the corrections stored in the files, if any. Quit soloiv and check the name against the files' `instrument_name`. |
| soloiv: `Unable to open cfac.fore` | `CFAC_FILES` names a file that is not in the directory soloiv was started from. Start soloiv in `<sweep_dir>`, from the shell the script opens, without changing directory first. |

## 10. Using the script on its own

`apply_cfac_all.sh` can be given to someone without the rest of tdr_navcorr: copy the one file and
run it from anywhere, as `./apply_cfac_all.sh <sweep_dir> [<cfac_file>]`. What changes then:

- The shell it opens keeps its prompt; the script says so before it opens it. `CFAC_FILES` is set
  as usual. (The `[navcorr ...]` prompt needs `lib/shell/` next to the script.)
- The check against `cases/` does not apply, and the log has a `Selection` line only if a
  `selection.txt` from `4_select_cfac.sh` is next to the cfac file.

What the person needs:

- **bash 3.2 or later** and the usual Unix tools (`find`, `sed`, `awk`, `cmp`, `date`; `shasum`
  or, failing that, `cksum`). Tested on macOS with its bash 3.2, from zsh, bash and sh; not yet
  tested on Linux.
- **soloiv, branch `fix/issue-25-editor-bugs` or later.** Older versions save an edit as a new
  file next to the original: the originals stay unedited and the check says `NOT DONE`. soloiv
  before commit `c14bcbb` (December 29, 2026) does not store the cfac values in the files, and
  `cfac_applied.log` is then the only record of the cfac applied.
- **Sweep files and a cfac file as described above**: CfRadial1 sweeps of one antenna, named
  `cfrad.<start>_to_<end>_<radar>_<scan>.nc` with a radar name ending in `-TM` or `-TS`, with the
  fields `VEL`, `WIDTH` and `SQI` ([Section 2](#2-prepare-the-sweep-directory)); a cfac in soloiv
  format with the altitude terms in km ([Section 4](#4-what-the-script-checks)).

This document links to the [user guide](user_guide.md), which has the figures of the soloiv
Editor, and to the [design notes](design_notes.md). Share them along with it, or share the
repository. `cfac_applied.log` records the user name, the host name and absolute paths; they go
along with the sweep files if those are passed on.

In tdr_navcorr, `stale_sweeps` and `radar_name` in the script are copies of the functions in
`lib/common.sh`, so that the script runs alone. Change both together.
