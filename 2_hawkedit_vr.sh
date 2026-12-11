#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Step 2: rebuild VR (and SW, NCP) of every sweep with HawkEdit, fore
# and aft, with the cfac of the next round applied
#
# Usage:
#   cd tdr_navcorr
#   ./2_hawkedit_vr.sh <case>
#
# <case> is the name of the case (its directory cases/<case>/). All the
# paths below are in that directory.
#
# This is the soloiv step of the navigation correction guide,
#   copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR
#   copy WIDTH to SW / copy SQI to NCP
# done by HawkEdit (LROSE) from the command line, without a window
# (lib/hawkedit.sh). For round N the cfac applied is the sum of rounds
# 1..N-1, archive/cfac.<radar>(N-1)_total_m (none in round 1), as in the
# soloiv flow.
#
# For each radar it writes
#   edit/fore/, edit/aft/   the sweep files with VR, SW and NCP, read by
#                           ./3_run_navcorr.sh; fore/ and aft/ (the
#                           files of step 1) are not changed
#   edit/<radar>/APPLIED    the round and the cfac applied, which
#                           ./3_run_navcorr.sh checks
# hawkedit/<radar>/ holds the work files while it runs (about 8 MB per
# sweep) and is removed at the end, or kept with the logs after an error.
#
# Then run ./3_run_navcorr.sh <case>, or let ./run_navcorr.sh <case> run
# all the rounds.
#
# Environment: HAWKEDIT (path of HawkEdit, if not on the PATH),
# HAWKEDIT_QPA (Qt platform, default offscreen), HAWKEDIT_TIMEOUT
# (seconds per radar, default 1800).
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"
# shellcheck source=lib/hawkedit.sh
source "$NAV_DIR/lib/hawkedit.sh"

usage() {
    echo "Usage: $0 <case>"
    print_cases "$NAV_DIR"
    exit 1
}
if [[ $# -ne 1 || "$1" == -* ]]; then usage; fi
resolve_case "$NAV_DIR" "$1" || exit 1
warn_old_layout "$NAV_DIR"
cd "$CASE_DIR"

for side in fore aft; do
    if ! ls "$side"/cfrad.*.nc > /dev/null 2>&1; then
        echo "Error: no sweep files in cases/$CASE/$side/. Run ./1_prepare_swp.sh first."
        exit 1
    fi
done
for p in RadxConvert ncdump; do
    if ! command -v "$p" > /dev/null 2>&1; then
        echo "Error: $p not found on the PATH."
        exit 1
    fi
done
hawkedit_bin > /dev/null || exit 1

# Round number = previous rounds in archive/ + 1
mkdir -p archive
migrate_total_names archive
PREV="$(last_round archive)"
N=$((PREV + 1))
echo "Case $CASE (cases/$CASE/), HawkEdit step for round $N"

for side in fore aft; do
    if [[ $PREV -ge 1 ]]; then
        cfac="archive/cfac.${side}${PREV}_total_m"
    else
        cfac="$NAV_DIR/params/cfac.zero"
    fi
    if [[ ! -f "$cfac" ]]; then
        echo "Error: $cfac not found."
        exit 1
    fi
    echo "  $side: cfac ${cfac#"$NAV_DIR"/} ..."
    t0=$SECONDS
    summary="$(hawkedit_rebuild_vr "$NAV_DIR" "$CASE_DIR/$side" "$cfac" \
        "$CASE_DIR/hawkedit/$side" "$CASE_DIR/edit/$side")" || {
        echo "Error: HawkEdit step failed for $side (work files in cases/$CASE/hawkedit/$side/)."
        exit 1
    }
    {
        echo "round $N"
        echo "cfac ${cfac#"$NAV_DIR"/}"
        cat "$cfac"
    } > "edit/$side/APPLIED"
    echo "  $side: $summary rebuilt in $((SECONDS - t0)) s -> cases/$CASE/edit/$side/"
done
rmdir hawkedit 2> /dev/null || true

echo "Next: ./3_run_navcorr.sh $CASE"
