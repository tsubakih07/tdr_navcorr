# tdr_navcorr design notes

Why the scripts work the way they do. How to use them is in the [user guide](user_guide.md);
the sign of the drift correction is explained there
([Section 7.2](user_guide.md#72-sign-of-the-drift-correction)). How the HawkEdit step was checked
against soloiv is in [Verification of the HawkEdit step](hawkedit_verification.md).

## Sweep files: CfRadial1, kept as step 1 wrote them

The sweep files are CfRadial1, one file per sweep: the format that `readnetcdf_DBZ_VR` reads and
RadxConvert writes by default. libRadx reads CfRadial2 georeference times wrongly, so the
RadxConvert steps would not work with CfRadial2.

On this branch, `fore/` and `aft/` hold the files of step 1 and are not changed. Each round,
`2_hawkedit_vr.sh` writes the sweeps with `VR` rebuilt to `edit/fore/` and `edit/aft/`, which
`3_run_navcorr.sh` reads. Every round starts from the same files and rebuilds `VR` from `VEL`,
which no step changes, so a round depends only on the cfac it applies, as in the soloiv flow. A
case of the soloiv flow (branch `main`) can be continued here: its `fore/` and `aft/` files hold
`VG`, `VR`, `SW` and `NCP` from soloiv, which the HawkEdit step leaves out when it reads them.
`swp/` still links to all sweep files, for looking at fore and aft together; no script reads it.

## The HawkEdit step

HawkEdit started without `-i` runs a script on a list of files and writes them to `-outdir`,
without a window (`lrose-core` 20261006). `lib/hawkedit.sh` does the step in four parts, for each
antenna:

1. **cfac into the files.** RadxConvert writes the cfac of the round to the `*_correction`
   variables (`read_georeference_corrections`; the georeference is not applied, so azimuth and
   elevation stay as recorded) and leaves out `VG`, `VR`, `SW` and `NCP`. HawkEdit's
   `REMOVE_AIRCRAFT_MOTION` with `SoloII = true` takes the cfac from these variables, as soloiv
   takes it from `CFAC_FILES`. This replaces the step-2 shell of the soloiv flow, with its
   `CFAC_FILES` and the radar-name check. The files go to `YYYYMMDD/` subdirectories: from the
   command line, HawkEdit looks for the files of its list two directories above the first one, and
   edits only that first file if they are not in a day directory.
2. **HawkEdit.** `lib/hawkedit/navcorr_vr.js`:

   ```text
   VR = REMOVE_AIRCRAFT_MOTION(VEL, 0, true)
   SW = WIDTH
   NCP = SQI
   ```

   The soloiv commands made `VG` and copied it to `VR`; in HawkEdit a field copied from a field
   made in the same script is not written, so `VR` is computed from `VEL` directly. Nyquist `0`
   takes the Nyquist velocity of each ray from the file; `true` selects Solo's `radar_angles`,
   with the cfac, and Solo's folding of the result into the Nyquist interval. The script has no
   comments, because HawkEdit looks for field names anywhere in its text.
3. **Back to 16 bits.** HawkEdit writes every field as 32-bit floats, uncompressed;
   `readnetcdf_DBZ_VR` reads only 16-bit integers (with `scale_factor` and `add_offset`).
   RadxConvert writes the fields back as 16-bit integers with the scale and offset that
   RadxConvert gives the Sigmet fields in step 1 (`params/RadxConvert_hawkedit_out.params`). `DBZ`,
   `VEL`, `WIDTH` and `SQI` then come back bit for bit, and `VR`, `SW` and `NCP` get the encoding
   soloiv gave them. With RadxConvert's dynamic scaling instead, the small changes in `DBZ` moved
   the surface that `cns_eldo_cai` finds enough to change the range delay by several cm.
4. **Record.** `edit/<radar>/APPLIED` holds the round and the cfac applied. `3_run_navcorr.sh`
   compares it with the cfac of the round before it adds the round to the sums. This replaces the
   file-time check of the soloiv flow: it shows not only that the files were rewritten but with
   which cfac.

The work files (about 8 MB per sweep) are removed when the step succeeds; after an error they stay
in `hawkedit/<radar>/` with the logs. HawkEdit runs with `QT_QPA_PLATFORM=offscreen` and is stopped
after `HAWKEDIT_TIMEOUT` seconds: on some errors it shows a message box that nobody could close.

## Stopping rule of run_navcorr.sh

A round is within the tolerances when every angle correction it found is at most `--angle-tol`
(0.001°) and the range delay and altitude corrections at most `--length-tol` (0.1 m). The loop
stops when `--settle` (2) rounds in a row are within them, or after round `--max-rounds` (10).
Rounds already in `archive/` count, so a case can be continued. The first round of that run is
suggested as the final cfac: it tests the first cumulative cfac whose corrections came out near
zero, the choice made for case `20241008I1_C1` in the user guide (Step 5). The defaults come from
that one case; `run_navcorr.sh` records the choice only with `--select`.

## Passing the applied cfac to cns_eldo_cai

`cns_eldo_cai` applies the `*_correction` values of the files to the aircraft attitude and position,
so they must hold the cfac applied in step 2. `3_run_navcorr.sh` writes it into the files when it
converts `edit/` to CfRadial in `cfradial/`:

- It copies `params/RadxConvert_cfradial_cfac0.params` to `corrections/RadxConvert.params` with
  `georeference_corrections_path` set to the absolute path of the cfac of the round:
  `params/cfac.zero` in round 1, and the previous round's `archive/cfac.foreN_total_m` or
  `archive/cfac.aftN_total_m` after that. Fore and aft sweeps are converted separately.
- RadxConvert writes the values unchanged (m, deg) to the `*_correction` variables, which
  `readnetcdf_DBZ_VR` needs and `cns_eldo_cai` applies to the aircraft attitude and position.

The files in `edit/` already hold the same values (step 2 wrote them); writing them again keeps
this step as in the soloiv flow, where soloiv wrote the files back with zero correction factors.

`params/RadxConvert_cfradial.params` is the same file with `read_georeference_corrections = FALSE`;
the scripts do not use it.

`cfradial/` and `corrections/` are cleared at the start of each round. What is worth keeping
goes to `archive/` (for round N: `cfac.*N`, `cns_eldo_caiN.log`, `DATA_cns_runN` and
`correctionsN/`, which holds the rest of `corrections/`).

## Altitude terms in m and km

In the DORADE correction block, `pressure_alt_corr` and `radar_alt_corr` are in km, and soloiv
(like solo and Radx) reads them so. `cns_eldo_cai` writes `pressure_alt_corr` in m
(`range_delay_corr` is in m in both). The values in m are also what the conversions need:
RadxConvert copies a cfac value to the `*_correction` variable without converting it and labels it
in metres (although Radx treats it as km internally), and `readnetcdf_DBZ_VR` reads it as metres.
The HawkEdit step reads the same files in m; `REMOVE_AIRCRAFT_MOTION` does not use the altitude
terms.

`3_run_navcorr.sh` therefore keeps the sums in m in `archive/` and divides the two altitude terms
by 1000 for `fore/cfac.fore` and `aft/cfac.aft`, in DORADE units for use in soloiv. The two kinds
of file look the same, so the files in m end in `_m`. Older runs named the sums `cfac.*N_total`;
`3_run_navcorr.sh` and `4_select_cfac.sh` rename them to `cfac.*N_total_m`.
