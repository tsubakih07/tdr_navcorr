#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Check on your own machine that the HawkEdit step gives the VR of soloiv
#
# Usage:
#   cd tdr_navcorr
#   tests/check_hawkedit.sh <case>
#
# <case> is a case of the soloiv flow (main branch) whose sweep files in
# fore/ and aft/ were last edited in soloiv, for example 20241008I1_C1. For
# each radar the script
#   1. finds the cfac that soloiv applied in that edit, from the file
#      times as 3_run_navcorr.sh on main does: the sum of rounds 1..k,
#      where round k is the last round saved before the edit (none if the
#      edit came before round 1),
#   2. rebuilds VR, SW and NCP from VEL, WIDTH and SQI with HawkEdit and
#      that cfac (lib/hawkedit.sh, as ./2_hawkedit_vr.sh does) into
#      cases/<case>/hawkedit_check/<radar>/,
#   3. compares them with the soloiv sweeps (tests/compare_with_soloiv.py).
# fore/, aft/, edit/ and archive/ are not changed. cases/<case>/hawkedit_check/
# is left for you to look at; delete it when done.
#
# Pass: the same gates valid; VR within one 0.01 m/s step of soloiv (or
# the same velocity folded by twice the Nyquist velocity); DBZ, VEL,
# WIDTH, SQI, SW and NCP identical. Result on case 20241008I1_C1 with
# LROSE 20261006 on Ubuntu 24.04: PASS (docs/hawkedit_verification.md).
#
# Needs HawkEdit, RadxConvert, ncdump, and a python with numpy and netCDF4
# ($PYTHON, else the first of python3, python and the noaa_tdr conda
# environment that has them).
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../lib/common.sh
source "$NAV_DIR/lib/common.sh"
# shellcheck source=../lib/hawkedit.sh
source "$NAV_DIR/lib/hawkedit.sh"

if [[ $# -ne 1 || "$1" == -* ]]; then
    echo "Usage: $0 <case>"
    print_cases "$NAV_DIR"
    exit 1
fi
resolve_case "$NAV_DIR" "$1" || exit 1
cd "$CASE_DIR"

py=""
for p in "${PYTHON:-}" python3 python "${HOME}/miniconda3/envs/noaa_tdr/bin/python"; do
    if [[ -n "$p" ]] && command -v "$p" > /dev/null 2>&1 \
        && "$p" -c "import numpy, netCDF4" > /dev/null 2>&1; then
        py="$p"; break
    fi
done
if [[ -z "$py" ]]; then
    echo "Error: no python with numpy and netCDF4 (set PYTHON=/path/to/python)."
    exit 1
fi
hawkedit_bin > /dev/null || exit 1

L="$(last_round archive)"
result=0
for side in fore aft; do
    first="$(find "$side" -maxdepth 1 -name 'cfrad.*.nc' | sort | head -1)"
    if [[ -z "$first" ]]; then
        echo "Error: no sweep files in cases/$CASE/$side/."
        exit 1
    fi
    if ! grep -qE "^[[:space:]]+[a-z0-9_]+ VR\(" <<< "$(ncdump -h "$first")"; then
        echo "Error: the sweep files in cases/$CASE/$side/ have no VR: not edited in soloiv."
        exit 1
    fi
    # the last round saved before the soloiv edit: every sweep file is newer
    # than its archive/cfac.<radar>k (archive/config.sh for k = 0)
    k=-1
    for ((r = L; r >= 0; r--)); do
        if [[ $r -ge 1 ]]; then ref="archive/cfac.$side$r"; else ref="archive/config.sh"; fi
        if [[ -f "$ref" && -z "$(stale_sweeps "$side" "$ref")" ]]; then k=$r; break; fi
    done
    if [[ $k -lt 0 ]]; then
        echo "Error: the sweep files in cases/$CASE/$side/ were not all edited after the same round."
        exit 1
    elif [[ $k -ge 1 ]]; then
        cfac="archive/cfac.${side}${k}_total_m"
    else
        cfac="$NAV_DIR/params/cfac.zero"
    fi
    echo "$side: soloiv edit after round $k, cfac ${cfac#"$NAV_DIR"/}"
    summary="$(hawkedit_rebuild_vr "$NAV_DIR" "$CASE_DIR/$side" "$cfac" \
        "$CASE_DIR/hawkedit_check/work_$side" "$CASE_DIR/hawkedit_check/$side")" || {
        echo "Error: HawkEdit step failed (work files in cases/$CASE/hawkedit_check/work_$side/)."
        exit 1
    }
    echo "  HawkEdit: $summary"
    "$py" "$NAV_DIR/tests/compare_with_soloiv.py" "$side" "hawkedit_check/$side" | sed 's/^/  /' \
        || result=1
done
echo ""
if [[ $result -eq 0 ]]; then
    echo "PASS: HawkEdit gives the VR of soloiv on case $CASE."
else
    echo "FAIL: see the tables above. Stay with the soloiv flow (main branch) for now."
fi
echo "(cases/$CASE/hawkedit_check/ can be deleted.)"
exit $result
