#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Choose the final cfac and record the choice
#
# Usage:
#   cd tdr_navcorr
#   ./4_select_cfac.sh <case>                  # table of all rounds
#   ./4_select_cfac.sh <case> K ["reason"]     # adopt the cfac tested in round K
#
# <case> is the name of the case (its directory cases/<case>/). All the
# paths below are in that directory.
#
# The corrections of round K (archive/cfac.*K) are the errors that
# cns_eldo_cai still finds with the cfac applied in step 2 before that
# round (./2_hawkedit_vr.sh): the sum of rounds 1..K-1 (none for
# K = 1). Following the guide, adopt the cfac whose corrections came
# out closest to zero: choose round K, and this script writes the sum of
# rounds 1..K-1, in DORADE units (altitude terms in km), to
#   archive/selected/cfac.fore, archive/selected/cfac.aft
# and records the choice in archive/selected/selection.txt (and one line
# per choice in archive/selected/history.txt).
#
# The latest sum (fore/cfac.fore, aft/cfac.aft after round N) has not
# been tested by a round yet. To adopt it, run ./2_hawkedit_vr.sh and
# ./3_run_navcorr.sh once more; it is then round N+1.
#
# ./run_navcorr.sh <case> --select calls this script with the first of
# the rounds in a row that were within its tolerances.
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"

if [[ $# -lt 1 || $# -gt 3 ]]; then
    echo "Usage: $0 <case> [K [\"reason\"]]"
    print_cases "$NAV_DIR"
    exit 1
fi
resolve_case "$NAV_DIR" "$1" || exit 1
shift
warn_old_layout "$NAV_DIR"
cd "$CASE_DIR"

if [[ ! -f archive/cfac.fore1 ]]; then
    echo "Error: no round in cases/$CASE/archive/. Run ./3_run_navcorr.sh $CASE first."
    exit 1
fi
migrate_total_names archive
LAST="$(last_round archive)"

# ------------------------------------------------------------
# Table: one row per round
# ------------------------------------------------------------
# angle: largest |correction| in deg of fore and aft
# range_delay, alt: largest |range_delay_corr|, |pressure_alt_corr| (m)
# dZsurf_sd, VDOPsurf_sd: spread of the surface height (m) and surface
#   Doppler velocity (m/s) misfits that cns_eldo_cai found with the
#   applied cfac (from archive/cns_eldo_caiK.log)
residual_sizes() {  # residual_sizes <cfac.foreK> <cfac.aftK>
    awk -F'=' '
        function abs(x) { return x < 0 ? -x : x }
        { name = $1; gsub(/[ \t]/, "", name); v = abs($2 + 0) }
        name == "range_delay_corr"  { if (v > rd)  rd = v;  next }
        name == "pressure_alt_corr" { if (v > alt) alt = v; next }
        name ~ /^(azimuth|elevation|heading|roll|pitch|drift|rot_angle|tilt)_corr$/ {
            if (v > ang) ang = v
        }
        END { printf "%.3f %.3f %.3f", ang, rd, alt }
    ' "$1" "$2"
}
log_stdv() {  # log_stdv <log> <label regex> <scale>: stdv of the first match
    awk -v pat="$2" -v scale="$3" '
        $0 ~ pat { split($0, a, ":"); n = split(a[2], f, " ");
                   printf "%.3f", f[3] * scale; found = 1; exit }
        END { if (!found) printf "nan" }
    ' "$1"
}

rows=""
for k in $(seq 1 "$LAST"); do
    case $k in
        1) applied="zero" ;;
        2) applied="round 1" ;;
        *) applied="sum of rounds 1-$((k - 1))" ;;
    esac
    log="archive/cns_eldo_cai$k.log"
    dz="nan"; vd="nan"
    if [[ -f "$log" ]]; then
        dz="$(log_stdv "$log" 'dZ_surf \\(km\\) sum_wghts' 1000)"
        vd="$(log_stdv "$log" 'VDOP_surf \\(m/s\\) sum_wghts' 1)"
    fi
    rows+="$k|$applied|$(residual_sizes "archive/cfac.fore$k" "archive/cfac.aft$k" | tr ' ' '|')|$dz|$vd"$'\n'
done

table="$(printf '%s' "$rows" | awk -F'|' '
    { for (i = 1; i <= NF; i++) c[NR, i] = $i
      for (i = 3; i <= 7; i++)
          if ($i != "nan" && (NR == 1 || !(i in min) || $i + 0 < min[i])) min[i] = $i + 0
      n = NR }
    END {
        printf "%5s  %-22s %10s %12s %9s %10s %12s\n", "round", "cfac applied",
               "angle", "range_delay", "alt", "dZsurf_sd", "VDOPsurf_sd"
        printf "%5s  %-22s %10s %12s %9s %10s %12s\n", "", "", "(deg)", "(m)", "(m)",
               "(m)", "(m/s)"
        for (r = 1; r <= n; r++) {
            printf "%5s  %-22s", c[r, 1], c[r, 2]
            w[3] = 10; w[4] = 12; w[5] = 9; w[6] = 10; w[7] = 12
            for (i = 3; i <= 7; i++)
                printf (" %" w[i] "s"), c[r, i] ((c[r, i] != "nan" && c[r, i] + 0 == min[i]) ? "*" : " ")
            printf "\n"
        }
    }')"

echo "Case $CASE (cases/$CASE/)"
echo "Corrections found in each round (largest |value| of fore and aft;"
echo "* = smallest in the column). Round K tests the cfac applied before it."
echo ""
echo "$table"
echo ""

if [[ $# -eq 0 ]]; then
    if [[ -f archive/selected/selection.txt ]]; then
        echo "Current choice: $(sed -n 's/^Adopted: //p' archive/selected/selection.txt)"
    fi
    echo "To adopt the cfac tested in round K:  ./4_select_cfac.sh $CASE K \"reason\""
    exit 0
fi

# ------------------------------------------------------------
# Record the choice
# ------------------------------------------------------------
K="$1"
REASON="${2:-}"
if ! [[ "$K" =~ ^[0-9]+$ ]] || [[ $K -lt 1 || $K -gt $LAST ]]; then
    echo "Error: K must be a round from 1 to $LAST."
    exit 1
fi
if [[ $K -eq 1 ]]; then
    src_fore="$NAV_DIR/params/cfac.zero"; src_aft="$NAV_DIR/params/cfac.zero"
    adopted="round 1: no cfac (all zero)"
else
    src_fore="archive/cfac.fore$((K - 1))_total_m"
    src_aft="archive/cfac.aft$((K - 1))_total_m"
    adopted="round $K: sum of rounds 1-$((K - 1)) (archive/cfac.*$((K - 1))_total_m)"
fi
for f in "$src_fore" "$src_aft"; do
    if [[ ! -f "$f" ]]; then echo "Error: $f not found."; exit 1; fi
done

radar_fore="$(radar_name fore 2> /dev/null || echo "fore radar")"
radar_aft="$(radar_name aft 2> /dev/null || echo "aft radar")"
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p archive/selected
to_soloiv_cfac "$src_fore" archive/selected/cfac.fore
to_soloiv_cfac "$src_aft"  archive/selected/cfac.aft
{
    echo "Final cfac for case $CASE"
    echo "Selected: $now by ${USER:-unknown}"
    echo "Adopted: $adopted"
    echo "Reason: ${REASON:-(none given)}"
    echo ""
    echo "Files (DORADE units: pressure_alt_corr, radar_alt_corr in km):"
    echo "  cfac.fore  for $radar_fore, from $src_fore"
    echo "  cfac.aft   for $radar_aft, from $src_aft"
    echo ""
    echo "Rounds 1-$LAST at the time of the choice:"
    echo "$table"
    echo ""
    echo "Versions of the tools: see archive/versions.txt"
} > archive/selected/selection.txt
echo "$now  $adopted  (${REASON:-no reason given})" >> archive/selected/history.txt

echo "Case $CASE, adopted: $adopted"
echo "  cases/$CASE/archive/selected/cfac.fore  ($radar_fore)"
echo "  cases/$CASE/archive/selected/cfac.aft   ($radar_aft)"
echo "Recorded in cases/$CASE/archive/selected/selection.txt"
if [[ $K -ne $LAST ]]; then
    echo "Note: fore/cfac.fore and aft/cfac.aft still hold the latest sum (rounds 1-$LAST)."
fi
