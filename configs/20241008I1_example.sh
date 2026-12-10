#!/usr/bin/env bash

# ============================================================
# Calibration leg for navigation correction (read by 1_prepare_swp.sh)
# Choose ~10 minutes of straight-and-level flight with clear
# surface echoes (outbound/inbound legs are usually good).
# The window below is only an example.
# ============================================================

# tdr_navcorr checkout that holds data/raw/TDR (input Sigmet RAW files)
BASE_DIR="${HOME}/git/tdr_navcorr"

CASE="20241008I1_example"

# Sigmet RAW directories: TM = fore (+20 deg), TS = aft (-20 deg)
RAW_DIRS=(
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TM"
    "${BASE_DIR}/data/raw/TDR/Milton/20241008I1/TS"
)

# Time window (UTC) -> HHMMSS_start/stop in DATA_cns_run
START_TIME="2024-10-08 09:18:00"
END_TIME="2024-10-08 09:28:00"

# Approx. lat/lon of the calibration leg -> LAT LON ORIGIN in DATA_cns_run
# check from the aircraft GPS data (e.g., from the TDR .raw or cfrad files)
LAT_ORIGIN="24.87"
LON_ORIGIN="-87.06"
