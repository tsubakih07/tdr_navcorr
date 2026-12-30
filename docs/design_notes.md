# tdr_navcorr design notes

Why the scripts work the way they do. How to use them is in the [user guide](user_guide.md);
the sign of the drift correction is explained there
([Section 7.2](user_guide.md#72-sign-of-the-drift-correction)).

## Sweep files: CfRadial1, in fore/ and aft/

The sweep files are CfRadial1, one file per sweep. soloiv (from branch
`fix/issue-25-editor-bugs`) writes an edit back to the same file, in the same format, and keeps
the georeference (AGL altitude, winds) and the correction variables, which hold the cfac after an
edit with one ([user guide, Section 7.1](user_guide.md#71-what-soloiv-stores-in-the-sweep-files)).
Older soloiv wrote a new file next to the original and dropped the winds. Of the formats soloiv
can write back, CfRadial1 is the one that `readnetcdf_DBZ_VR` reads and RadxConvert writes by
default. The others:

- DORADE is being phased out of soloiv, and soloiv refuses a DORADE edit when Radx would re-pack
  a field.
- libRadx reads CfRadial2 georeference times wrongly. soloiv works around this, but the
  RadxConvert step of `3_run_navcorr.sh` would not.

soloiv saves through a temporary file and a rename, which replaces a symbolic link by a new file.
The sweep files therefore live in `fore/` and `aft/`, where soloiv edits them, and `swp/` holds
only links to them, from which `3_run_navcorr.sh` reads the edited files. The links are relative
(`../fore/…`), so they move with the case directory.

## The step-2 shell

soloiv applies the cfac file named by the environment variable `CFAC_FILES` (for example
`CFAC_FILES="N43RF-TM > cfac.fore"`) and looks for that file in the directory it is started from.
A script cannot change the directory or the environment of the shell that runs it, so
`2_prepare_solo_edit.sh` opens a new shell in `cases/<case>/fore/` or `aft/` with `CFAC_FILES`
exported. Typing `exit` ends that shell and `CFAC_FILES` with it; left set, `CFAC_FILES` would
make soloiv look for a cfac file wherever it is started.

- **Radar name.** It is taken from the sweep file names in `fore/` or `aft/`
  (`cfrad.<start>_to_<end>_<radar>_<scan>.nc`), so the same script works for N42RF and N43RF.
  soloiv applies a cfac only if this name is part of the first 8 characters of the file's
  `instrument_name`; if it is not, soloiv applies none and prints nothing. Hence the check for
  `Opening cfac file` in the guide.
- **Relative file name.** `CFAC_FILES` names `cfac.fore` (or `cfac.aft`) relative to the
  directory, so each case's shell applies that case's cfac.
- **Round 1.** `fore/cfac.fore` and `aft/cfac.aft` do not exist until `3_run_navcorr.sh` writes
  them, and soloiv stops with `Unable to open cfac.fore` if `CFAC_FILES` names a missing file. The
  script therefore leaves `CFAC_FILES` unset when the file is not there, and unsets any value left
  in your shell.
- **Prompt.** The prompt starts with `[navcorr <case> fore]` (or `aft`). In zsh the script points
  `ZDOTDIR` to a directory of its own in `$TMPDIR` whose startup files (`lib/shell/zshenv`,
  `lib/shell/zshrc`) read yours and then add the tag; in bash it uses
  `--rcfile lib/shell/bashrc`. Other shells get no tag.
- **No nesting.** The shell exports `NAVCORR_CASE`, and the script refuses to run when it is set.

## Passing the applied cfac to cns_eldo_cai

soloiv stores the cfac it applied in the `*_correction` variables of the sweep files, but with the
altitude terms in km; versions before commit `c14bcbb` (December 29, 2026) store nothing
([user guide, Section 7.1](user_guide.md#71-what-soloiv-stores-in-the-sweep-files)). `cns_eldo_cai`
needs them in m ([below](#altitude-terms-in-m-and-km)). `3_run_navcorr.sh` therefore writes the
applied cfac into the files itself when it converts `swp/` to CfRadial in `cfradial/`:

- It copies `params/RadxConvert_cfradial_cfac0.params` to `corrections/RadxConvert.params` with
  `georeference_corrections_path` set to the absolute path of the cfac of the round:
  `params/cfac.zero` in round 1, and the previous round's `archive/cfac.foreN_total_m` or
  `archive/cfac.aftN_total_m` after that. Fore (`*-TM_*`) and aft (`*-TS_*`) sweeps are converted
  separately.
- RadxConvert writes the values unchanged (m, deg) to the `*_correction` variables, in place of
  those that soloiv stored. `readnetcdf_DBZ_VR` needs these variables, and `cns_eldo_cai` applies
  them to the aircraft attitude and position.

`params/RadxConvert_cfradial.params` is the same file with `read_georeference_corrections = FALSE`;
the scripts do not use it.

`cfradial/` and `corrections/` are cleared at the start of each round. What is worth keeping
goes to `archive/` (for round N: `cfac.*N`, `cns_eldo_caiN.log`, `DATA_cns_runN` and
`correctionsN/`, which holds the rest of `corrections/`).

## Altitude terms in m and km

In the DORADE correction block, `pressure_alt_corr` and `radar_alt_corr` are in km, and soloiv
(like solo and Radx) reads them so. `cns_eldo_cai` writes `pressure_alt_corr` in m
(`range_delay_corr` is in m in both). The values in m are also what the conversion in step 3
needs: RadxConvert copies a cfac value to the `*_correction` variable without converting it and
labels it in metres (although Radx treats it as km internally), and `readnetcdf_DBZ_VR` reads it
as metres.

`3_run_navcorr.sh` therefore keeps the sums in m in `archive/` and divides the two altitude terms
by 1000 for `fore/cfac.fore` and `aft/cfac.aft`. The two kinds of file look the same, so the files
in m end in `_m`. Older runs named the sums `cfac.*N_total`; `3_run_navcorr.sh` and
`4_select_cfac.sh` rename them to `cfac.*N_total_m`.
