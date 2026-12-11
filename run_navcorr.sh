#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# All the rounds of one case in one command
#
# Usage:
#   cd tdr_navcorr
#   ./run_navcorr.sh <case> [--max-rounds N] [--angle-tol DEG]
#                           [--length-tol M] [--settle K] [--select]
#
# Repeats ./2_hawkedit_vr.sh <case> and ./3_run_navcorr.sh <case> until
# K rounds in a row are within the tolerances, or until round N, then
# prints the table of ./4_select_cfac.sh <case>. Continues from the last
# round in archive/ (a case of the soloiv flow too).
#
# A round is within the tolerances when every angle correction it found
# (tilt, rotation angle, pitch, drift, heading, roll, azimuth, elevation;
# fore and aft) is at most DEG in size and the range delay and altitude
# corrections are at most M.
#
# Options (defaults in brackets):
#   --max-rounds N    stop after round N [10]
#   --angle-tol DEG   [0.001]
#   --length-tol M    [0.1]
#   --settle K        rounds in a row within the tolerances [2]
#   --select          also record the first of those K rounds as the
#                     final cfac with ./4_select_cfac.sh (otherwise the
#                     choice is left to you, with the command printed)
#
# The defaults follow case 20241008I1_C1 (user guide, Step 4): from round 4
# on, every correction stayed below 0.1 m and 0.001 deg. They are a
# starting point, not a tested threshold.
#
# Exit status: 0 converged, 2 not converged by round N, 1 a step failed
# (for example echo at flight level: 3_run_navcorr.sh stops, nothing of
# that round is saved).
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"

usage() {
    echo "Usage: $0 <case> [--max-rounds N] [--angle-tol DEG] [--length-tol M] [--settle K] [--select]"
    print_cases "$NAV_DIR"
    exit 1
}

MAX_ROUNDS=10
ANGLE_TOL=0.001
LENGTH_TOL=0.1
SETTLE=2
SELECT=0
CASE_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-rounds) MAX_ROUNDS="${2:-}"; shift 2 ;;
        --angle-tol)  ANGLE_TOL="${2:-}";  shift 2 ;;
        --length-tol) LENGTH_TOL="${2:-}"; shift 2 ;;
        --settle)     SETTLE="${2:-}";     shift 2 ;;
        --select)     SELECT=1;            shift ;;
        -*)           usage ;;
        *)            if [[ -n "$CASE_ARG" ]]; then usage; fi
                      CASE_ARG="$1"; shift ;;
    esac
done
if [[ -z "$CASE_ARG" ]]; then usage; fi
for v in "$MAX_ROUNDS" "$SETTLE"; do
    if [[ ! "$v" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: --max-rounds and --settle take a whole number (got '$v')."
        exit 1
    fi
done
for v in "$ANGLE_TOL" "$LENGTH_TOL"; do
    if [[ ! "$v" =~ ^[0-9]*\.?[0-9]+$ ]]; then
        echo "Error: --angle-tol and --length-tol take a number (got '$v')."
        exit 1
    fi
done
resolve_case "$NAV_DIR" "$CASE_ARG" || exit 1
warn_old_layout "$NAV_DIR"

# round_size <cfac files...>: largest |angle correction| (deg) and largest
# |range delay or altitude correction| (m) in a round's cfac files
round_size() {
    awk -F'=' '
        { name = $1; gsub(/[ \t]/, "", name); v = $2 + 0; if (v < 0) v = -v }
        name ~ /^(azimuth|elevation|heading|roll|pitch|drift|rot_angle|tilt)_corr$/ { if (v > a) a = v }
        name ~ /^(range_delay|pressure_alt|radar_alt)_corr$/ { if (v > l) l = v }
        END { printf "%.3f %.3f\n", a, l }
    ' "$@"
}

# within <angle> <length>: true if both are within the tolerances
within() {
    awk -v a="$1" -v l="$2" -v ta="$ANGLE_TOL" -v tl="$LENGTH_TOL" \
        'BEGIN { exit !(a <= ta + 1e-9 && l <= tl + 1e-9) }'
}

archive="$CASE_DIR/archive"
mkdir -p "$archive"
migrate_total_names "$archive"
streak=0
converged=0
log="$archive/run_navcorr.log"
echo "Case $CASE: rounds until $SETTLE in a row within ${ANGLE_TOL} deg and ${LENGTH_TOL} m (at most round $MAX_ROUNDS)"
echo "run_navcorr.sh $CASE  $(date -u +%Y-%m-%dT%H:%M:%SZ)  max-rounds $MAX_ROUNDS angle-tol $ANGLE_TOL length-tol $LENGTH_TOL settle $SETTLE" >> "$log"

# rounds already in archive/ count toward the streak
PREV="$(last_round "$archive")"
for ((k = 1; k <= PREV; k++)); do
    read -r a l <<< "$(round_size "$archive/cfac.fore$k" "$archive/cfac.aft$k")"
    if within "$a" "$l"; then streak=$((streak + 1)); else streak=0; fi
done
if [[ $PREV -ge 1 ]]; then
    echo "  $PREV round(s) already in archive/; last $streak within the tolerances"
fi

while [[ $streak -lt $SETTLE ]]; do
    PREV="$(last_round "$archive")"
    N=$((PREV + 1))
    if [[ $N -gt $MAX_ROUNDS ]]; then break; fi
    echo "================ round $N ================"
    t0=$SECONDS
    "$NAV_DIR/2_hawkedit_vr.sh" "$CASE" || { echo "Error: step 2 failed in round $N."; exit 1; }
    NAVCORR_NO_OPEN=1 "$NAV_DIR/3_run_navcorr.sh" "$CASE" || { echo "Error: step 3 failed in round $N."; exit 1; }
    if [[ "$(last_round "$archive")" -ne $N ]]; then
        echo "Error: round $N was not saved in archive/."
        exit 1
    fi
    read -r a l <<< "$(round_size "$archive/cfac.fore$N" "$archive/cfac.aft$N")"
    if within "$a" "$l"; then streak=$((streak + 1)); else streak=0; fi
    line="round $N: largest correction ${a} deg, ${l} m; $streak in a row within the tolerances; $((SECONDS - t0)) s"
    echo ">>> $line"
    echo "  $line" >> "$log"
done
if [[ $streak -ge $SETTLE ]]; then converged=1; fi

N="$(last_round "$archive")"
echo ""
"$NAV_DIR/4_select_cfac.sh" "$CASE"
echo ""
if [[ $converged -eq 1 ]]; then
    K=$((N - SETTLE + 1))
    reason="first of $SETTLE rounds in a row with all corrections within ${ANGLE_TOL} deg and ${LENGTH_TOL} m (run_navcorr.sh)"
    echo "Converged: rounds $K-$N are within ${ANGLE_TOL} deg and ${LENGTH_TOL} m."
    echo "  converged after round $N; suggested final cfac: round $K" >> "$log"
    if [[ $SELECT -eq 1 ]]; then
        "$NAV_DIR/4_select_cfac.sh" "$CASE" "$K" "$reason"
    else
        echo "To adopt the cfac tested in round $K (or choose another round from the table):"
        echo "  ./4_select_cfac.sh $CASE $K \"$reason\""
    fi
else
    echo "Not converged by round $N: fewer than $SETTLE rounds in a row within ${ANGLE_TOL} deg and ${LENGTH_TOL} m."
    echo "  Check the convergence plot and the calibration leg (docs/why_period_matters.md)."
    echo "  not converged by round $N" >> "$log"
fi
plot="$archive/cfac_convergence.png"
if [[ -f "$plot" ]]; then
    echo "Convergence plot: cases/$CASE/archive/cfac_convergence.png"
    if [[ -z "${NAVCORR_NO_OPEN:-}" ]] && command -v open > /dev/null 2>&1; then open "$plot"; fi
fi
if [[ $converged -eq 1 ]]; then exit 0; else exit 2; fi
