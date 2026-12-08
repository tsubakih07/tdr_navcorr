#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# One round of navigation correction (navcorr_guide_doc.pdf,
# "Main Navigation Correction")
#
# Usage:
#   cd tdr_navcorr
#   ./3_run_navcorr.sh            # after the soloiv step on fore/ and aft/
#   ./3_run_navcorr.sh --force    # skip the "soloiv step redone?" check
#
# Steps:
#   1. RadxConvert swp/ -> cfradial/, with the cfac applied in soloiv
#      for this round (sum of the previous rounds; zero in round 1)
#      written to the *_correction variables
#   2. readnetcdf_DBZ_VR -> cfradial/N.txt
#   3. cns_eldo_cai DATA_cns_run -> corrections/cfac.aft, cfac.fore
#   4. archive/cfac.aftN, cfac.foreN   (this round's values, drift_corr
#                                       sign flipped for soloiv)
#      archive/cfac.*N_total           (sum of all rounds so far, m)
#      aft/cfac.aft, fore/cfac.fore    (same sum, altitude terms in km,
#                                       to export to soloiv)
#
# Then in soloiv, for each of fore/ and aft/:
#   ./2_prepare_step2.sh fore   (or aft), start soloiv from the new shell,
#   copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR,
#   then type `exit`
# and run this script again until the values are close to zero.
# ============================================================

FORCE=0
if [[ "${1:-}" == "--force" ]]; then FORCE=1; fi

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$NAV_DIR"

if ! ls swp/cfrad.*.nc > /dev/null 2>&1; then
    echo "Error: no sweep files in swp/. Run ./1_prepare_swp.sh first."
    exit 1
fi
if [[ ! -f DATA_cns_run ]]; then
    echo "Error: DATA_cns_run not found. Run ./1_prepare_swp.sh first."
    exit 1
fi

# Round number = previous rounds in archive/ + 1
N=1
while [[ -f "archive/cfac.fore$N" ]]; do N=$((N + 1)); done
PREV=$((N - 1))

# The sums below assume the swp files were re-edited in solo with the
# previous cfac. Stop if no sweep file changed since the last round.
if [[ $PREV -ge 1 && $FORCE -eq 0 ]]; then
    if [[ -z "$(find -L swp -name 'cfrad.*.nc' -newer "archive/cfac.fore$PREV" | head -1)" ]]; then
        echo "Error: no sweep file in swp/ changed since round $PREV."
        echo "Apply fore/cfac.fore and aft/cfac.aft in solo first (or use --force)."
        exit 1
    fi
fi
echo "Round $N"

# ------------------------------------------------------------
# 1. swp -> CfRadial
# ------------------------------------------------------------
# soloiv applies CFAC_FILES when it rebuilds VR, but writes the sweep
# files back with their own (zero) correction factors. cns_eldo_cai
# applies the *_correction values of the files to the aircraft attitude
# and position, so they must hold the cfac that soloiv applied: the sum
# of the previous rounds (zero in round 1). RadxConvert reads it from
# the cfac file and writes it unchanged (m, deg) to *_correction.
if [[ $PREV -ge 1 ]]; then
    cfac_fore="archive/cfac.fore${PREV}_total"
    cfac_aft="archive/cfac.aft${PREV}_total"
else
    cfac_fore="params/cfac.zero"
    cfac_aft="params/cfac.zero"
fi
for f in "$cfac_fore" "$cfac_aft"; do
    if [[ ! -f "$f" ]]; then
        echo "Error: $f not found."
        exit 1
    fi
done

rm -rf cfradial corrections
mkdir -p cfradial corrections

to_cfradial() {  # to_cfradial <cfac file> <sweep files...>
    local cfac="$1"
    shift
    sed "s#^georeference_corrections_path = .*#georeference_corrections_path = \"${NAV_DIR}/${cfac}\";#" \
        params/RadxConvert_cfradial_cfac0.params > corrections/RadxConvert.params
    RadxConvert -params corrections/RadxConvert.params -outdir ./cfradial \
        -f "$@" >> corrections/RadxConvert.log 2>&1 || {
        echo "Error: RadxConvert failed, see corrections/RadxConvert.log"
        exit 1
    }
}
echo "Converting sweep files to CfRadial..."
echo "  fore: corrections from $cfac_fore"
echo "  aft:  corrections from $cfac_aft"
fore_files=(swp/cfrad.*-TM_*.nc)
aft_files=(swp/cfrad.*-TS_*.nc)
[[ -e "${fore_files[0]}" ]] && to_cfradial "$cfac_fore" "${fore_files[@]}"
[[ -e "${aft_files[0]}" ]] && to_cfradial "$cfac_aft" "${aft_files[@]}"

first_nc="$(ls cfradial/cfrad.*.nc | head -1)"
header="$(ncdump -h "$first_nc")"
for v in DBZ VR SW NCP; do
    if ! grep -qE "^\s+short ${v}\(" <<< "$header"; then
        echo "Error: field $v not in the sweep files."
        echo "Do the solo step first: ./2_prepare_step2.sh fore (then aft)."
        exit 1
    fi
done

# ------------------------------------------------------------
# 2. Extract rays to text
# ------------------------------------------------------------
(
    cd cfradial
    ls -1 cfrad.*.nc > filelist.tmp
    { wc -l < filelist.tmp | tr -d ' '; cat filelist.tmp; } > filelist
    rm filelist.tmp
)
NUMFILES="$(head -1 cfradial/filelist)"
echo "Extracting rays from $NUMFILES CfRadial files..."
(cd cfradial && ../readnetcdf_DBZ_VR filelist > readnetcdf.log 2>&1) || {
    echo "Error: readnetcdf_DBZ_VR failed, see cfradial/readnetcdf.log"
    exit 1
}

# keep line 3 of DATA_cns_run (number of files) in step with cfradial/
sed -i '' -E "3s/^[[:space:]]*[0-9A-Z_]+/${NUMFILES}/" DATA_cns_run

# ------------------------------------------------------------
# 3. Navigation correction
# ------------------------------------------------------------
echo "Running cns_eldo_cai..."
./cns_eldo_cai DATA_cns_run > corrections/cns_eldo_cai.log 2>&1 || {
    echo "Error: cns_eldo_cai failed, see corrections/cns_eldo_cai.log"
    exit 1
}

# ------------------------------------------------------------
# 4. Archive this round and update the cumulative cfac files
# ------------------------------------------------------------
# cns_eldo_cai solves for a heading error (D_HEADING in its log) and
# writes it as drift_corr. In cns_eldo_cai this error turns the beam with
# the aircraft velocity fixed; in soloiv, drift_corr turns the track
# (heading + drift) with the beam fixed, so it changes the aircraft
# motion removed from VR by the same amount with the opposite sign.
# Written as is, the drift correction doubles every round. Flip its sign
# for soloiv. corrections/ keeps the values as cns_eldo_cai wrote them.
to_soloiv_drift() {  # to_soloiv_drift <cns_eldo_cai cfac> <output>
    awk -F'=' '
        { name = $1; gsub(/[ \t]/, "", name) }
        name == "drift_corr" {
            v = -$2; if (v == 0) v = 0   # no "-0.000"
            printf "%s=%8.3f\n", $1, v; next
        }
        { print }
    ' "$1" > "$2.tmp" && mv "$2.tmp" "$2"
}
to_soloiv_drift corrections/cfac.aft  "archive/cfac.aft$N"
to_soloiv_drift corrections/cfac.fore "archive/cfac.fore$N"
cp corrections/cns_eldo_cai.log "archive/cns_eldo_cai$N.log"
cp DATA_cns_run "archive/DATA_cns_run$N"

add_cfac() {  # add_cfac <previous total or ""> <this round> <output>
    awk -F'=' '
        FILENAME == ARGV[1] { prev[$1] = $2; next }
        { printf "%s= %8.3f\n", $1, $2 + prev[$1] }
    ' "${1:-/dev/null}" "$2" > "$3.tmp" && mv "$3.tmp" "$3"
}
# The sums are kept in archive/ in the units cns_eldo_cai writes
# (pressure_alt_corr in m), which is also what step 1 needs.
prev_fore=""; prev_aft=""
if [[ $PREV -ge 1 ]]; then
    prev_fore="archive/cfac.fore${PREV}_total"
    prev_aft="archive/cfac.aft${PREV}_total"
fi
add_cfac "$prev_fore" "archive/cfac.fore$N" "archive/cfac.fore${N}_total"
add_cfac "$prev_aft"  "archive/cfac.aft$N"  "archive/cfac.aft${N}_total"

# soloiv (as solo and Radx) takes pressure_alt_corr and radar_alt_corr
# in km (DORADE correction block); cns_eldo_cai writes them in m.
# Convert them for the cfac files given to soloiv.
to_soloiv_cfac() {  # to_soloiv_cfac <total in cns_eldo_cai units> <output>
    awk -F'=' '
        { name = $1; gsub(/[ \t]/, "", name) }
        name == "pressure_alt_corr" || name == "radar_alt_corr" {
            printf "%s= %10.6f\n", $1, $2 / 1000.; next
        }
        { print }
    ' "$1" > "$2.tmp" && mv "$2.tmp" "$2"
}
to_soloiv_cfac "archive/cfac.fore${N}_total" fore/cfac.fore
to_soloiv_cfac "archive/cfac.aft${N}_total"  aft/cfac.aft

echo ""
echo "Round $N corrections (archive/cfac.*$N):"
paste "archive/cfac.fore$N" "archive/cfac.aft$N" | awk -F'\t' '{printf "  fore: %-32s aft: %s\n", $1, $2}'
echo ""
echo "Cumulative cfac: archive/cfac.fore${N}_total, archive/cfac.aft${N}_total (m);"
echo "  for soloiv (altitude terms in km): fore/cfac.fore, aft/cfac.aft."

# ------------------------------------------------------------
# 5. Plot the corrections of all rounds (convergence check)
# ------------------------------------------------------------
# Needs a python with matplotlib: $PYTHON if set, else the first of
# python3 / python / the noaa_tdr conda env that can import it.
# A failure here only warns: the round itself is already saved.
plot_png="archive/cfac_convergence.png"
plot_py=""
for p in "${PYTHON:-}" python3 python "${HOME}/miniconda3/envs/noaa_tdr/bin/python"; do
    if [[ -n "$p" ]] && command -v "$p" > /dev/null 2>&1 \
        && "$p" -c "import matplotlib" > /dev/null 2>&1; then
        plot_py="$p"; break
    fi
done
echo ""
if [[ -z "$plot_py" ]]; then
    echo "Warning: no python with matplotlib found (set PYTHON=...); skipped the plot."
elif MPLBACKEND=Agg "$plot_py" plot_cfac.py archive "$plot_png" > /dev/null; then
    echo "Convergence plot: $plot_png"
    if command -v open > /dev/null 2>&1; then
        open "$plot_png"
    elif command -v xdg-open > /dev/null 2>&1; then
        xdg-open "$plot_png" > /dev/null 2>&1 &
    fi
else
    echo "Warning: plot_cfac.py failed; skipped the plot."
fi
echo "------------------------------------------------------------"
echo "Next: in soloiv, on all sweeps of each radar"
echo "  fore: ./2_prepare_step2.sh fore   (start soloiv from the new shell)"
echo "  aft:  ./2_prepare_step2.sh aft"
echo "  copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR, then exit"
echo "then ./3_run_navcorr.sh again until the values are close to zero."
echo "------------------------------------------------------------"
