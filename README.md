# Navigation correction for NOAA P-3 TDR

This repository retrieves navigation and pointing corrections (cfac files) for the fore and aft
antennas of the NOAA P-3 Tail Doppler Radar. It wraps the navigation code of
[Airborne-Radar-QC](https://github.com/mmbell/Airborne-Radar-QC) (`readnetcdf_DBZ_VR`,
`cns_eldo_cai`, based on Georgis et al. 2000) and follows the
[navigation correction guide](https://github.com/NCAR/lrose-HawkEdit/blob/main/navcorr_guide_doc.docx).
The method fits the surface echo during a *calibration leg*, about 10 minutes of
straight-and-level flight, in rounds, until the corrections are close to zero. The scripts run
the command-line steps and keep track of the rounds, the sums and the units; rebuilding the
Doppler velocity in soloiv between rounds is still done by hand.

## Documentation

- [User guide](docs/user_guide.md): setup, choosing a calibration leg, the procedure step by
  step, files and units, troubleshooting. Start with its [Quick
  start](docs/user_guide.md#2-quick-start).
- [Design notes](docs/design_notes.md): why the scripts work the way they do.
- [Why the choice of calibration leg matters](docs/why_period_matters.md): echo at flight level
  breaks `cns_eldo_cai`; how to choose a calibration leg that avoids it.
- [Applying the final cfac to a flight](docs/apply_cfac_all.md): `apply_cfac_all.sh`, which
  applies the final cfac to the sweeps of a flight in soloiv and records which cfac was applied.

## Requirements

- [Airborne-Radar-QC](https://github.com/mmbell/Airborne-Radar-QC) navigation tools
- [LROSE](https://github.com/ncar/lrose-core) (RadxConvert; HawkEye optional)
- `ncdump` 
- Python with numpy, netCDF4 and matplotlib
- soloiv (branch `fix/issue-25-editor-bugs` or later).

&#8594; How to build and link them: [One-time setup](docs/user_guide.md#3-one-time-setup).

## Repository layout

```text
tdr_navcorr/
├── 0_find_period.py        # step 0: candidate calibration legs of a flight (plot + config lines)
├── 1_prepare_swp.sh        # step 1: set up one calibration leg (case) from its config
├── 2_prepare_solo_edit.sh  # steps 2 and 4: shell in fore/ or aft/ of a case, for soloiv
├── 3_run_navcorr.sh        # step 3: one round of navigation correction
├── 4_select_cfac.sh        # step 5: choose and record the final cfac
├── apply_cfac_all.sh       # apply the final cfac to the sweeps of a flight, in soloiv
├── list_cases.sh           # all cases and where each one stands
├── start_over.sh           # delete one case (asks first)
├── plot_cfac.py            # convergence plot of all rounds (run by step 3)
├── configs/                # one config per calibration leg: case name, RAW files, window, origin
├── params/                 # cns_eldo_cai template, RadxConvert params, all-zero cfac
├── lib/                    # helpers sourced by the scripts; startup files of the step-2 shell
├── docs/                   # user guide, design notes, figures
│
│   (not tracked by git)
├── readnetcdf_DBZ_VR -> …     # links to the Airborne-Radar-QC programs
├── cns_eldo_cai -> …
├── periods/<flight>/       # output of 0_find_period.py
└── cases/<case>/           # working directory and results of each case
```

The layout of a case directory is in
[Files and units](docs/user_guide.md#6-files-and-units).
