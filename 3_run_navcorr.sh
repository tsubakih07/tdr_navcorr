#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# One round of navigation correction (navcorr_guide_doc.pdf,
# "Main Navigation Correction")
#
# Usage:
#   cd tdr_navcorr
#   ./run_navcorr.sh            # after the solo step on swp/
#   ./run_navcorr.sh --force    # skip the "solo step redone?" check
#
# Steps:
#   1. RadxConvert swp/ -> cfradial/
#   2. readnetcdf_DBZ_VR -> cfradial/N.txt
#   3. cns_eldo_cai DATA_cns_run -> corrections/cfac.aft, cfac.fore
#   4. archive/cfac.aftN, cfac.foreN   (this round's values)
#      aft/cfac.aft, fore/cfac.fore    (sum of all rounds so far,
#                                       to export to solo)
#
# Then in solo, for each of fore/ and aft/:
#   cd fore; export CFAC_FILES="N43RF-TM > cfac.fore"
#   cd aft;  export CFAC_FILES="N43RF-TS > cfac.aft"
#   copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR
# and run this script again until the values are close to zero.
# ============================================================

FORCE=0
if [[ "${1:-}" == "--force" ]]; then FORCE=1; fi

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$NAV_DIR"

if ! ls swp/swp.* > /dev/null 2>&1; then
    echo "Error: no sweep files in swp/. Run ./prepare_swp.sh first."
    exit 1
fi
if [[ ! -f DATA_cns_run ]]; then
    echo "Error: DATA_cns_run not found. Run ./prepare_swp.sh first."
    exit 1
fi

# Round number = previous rounds in archive/ + 1
N=1
while [[ -f "archive/cfac.fore$N" ]]; do N=$((N + 1)); done
PREV=$((N - 1))

# The sums below assume the swp files were re-edited in solo with the
# previous cfac. Stop if no sweep file changed since the last round.
if [[ $PREV -ge 1 && $FORCE -eq 0 ]]; then
    if [[ -z "$(find swp -name 'swp.*' -newer "archive/cfac.fore$PREV" | head -1)" ]]; then
        echo "Error: no sweep file in swp/ changed since round $PREV."
        echo "Apply fore/cfac.fore and aft/cfac.aft in solo first (or use --force)."
        exit 1
    fi
fi
echo "Round $N"

# ------------------------------------------------------------
# 1. swp -> CfRadial
# ------------------------------------------------------------
rm -rf cfradial corrections
mkdir -p cfradial corrections

echo "Converting sweep files to CfRadial..."
RadxConvert -params params/RadxConvert_cfradial.params -outdir ./cfradial \
    -f swp/swp.* > corrections/RadxConvert.log 2>&1 || {
    echo "Error: RadxConvert failed, see corrections/RadxConvert.log"
    exit 1
}

first_nc="$(ls cfradial/cfrad.*.nc | head -1)"
header="$(ncdump -h "$first_nc")"
for v in DBZ VR SW NCP; do
    if ! grep -qE "^\s+short ${v}\(" <<< "$header"; then
        echo "Error: field $v not in the sweep files."
        echo "Do the solo step first (copy VEL to VG, remove-aircraft-motion in VG,"
        echo "copy VG to VR, copy WIDTH to SW, copy SQI to NCP)."
        exit 1
    fi
done
# readnetcdf_DBZ_VR needs the *_correction variables. Add zero ones
# only if the sweep files carry none.
if ! grep -q "azimuth_correction" <<< "$header"; then
    echo "No correction variables in swp; adding zero corrections..."
    rm -f cfradial/cfrad.*.nc
    RadxConvert -params params/RadxConvert_cfradial_cfac0.params -outdir ./cfradial \
        -f swp/swp.* >> corrections/RadxConvert.log 2>&1
fi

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
cp corrections/cfac.aft  "archive/cfac.aft$N"
cp corrections/cfac.fore "archive/cfac.fore$N"
cp corrections/cns_eldo_cai.log "archive/cns_eldo_cai$N.log"
cp DATA_cns_run "archive/DATA_cns_run$N"

add_cfac() {  # add_cfac <previous total or ""> <this round> <output>
    awk -F'=' '
        FILENAME == ARGV[1] { prev[$1] = $2; next }
        { printf "%s= %8.3f\n", $1, $2 + prev[$1] }
    ' "${1:-/dev/null}" "$2" > "$3.tmp" && mv "$3.tmp" "$3"
}
prev_fore=""; prev_aft=""
[[ $PREV -ge 1 && -f fore/cfac.fore ]] && prev_fore=fore/cfac.fore
[[ $PREV -ge 1 && -f aft/cfac.aft ]] && prev_aft=aft/cfac.aft
add_cfac "$prev_fore" "archive/cfac.fore$N" fore/cfac.fore
add_cfac "$prev_aft"  "archive/cfac.aft$N"  aft/cfac.aft
cp fore/cfac.fore "archive/cfac.fore${N}_total"
cp aft/cfac.aft   "archive/cfac.aft${N}_total"

echo ""
echo "Round $N corrections (archive/cfac.*$N):"
paste "archive/cfac.fore$N" "archive/cfac.aft$N" | awk -F'\t' '{printf "  fore: %-32s aft: %s\n", $1, $2}'
echo ""
echo "Cumulative cfac written to fore/cfac.fore and aft/cfac.aft."
echo "Next: in solo"
echo "  cd fore; export CFAC_FILES=\"N43RF-TM > cfac.fore\"  (aft: \"N43RF-TS > cfac.aft\")"
echo "  copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR"
echo "then ./run_navcorr.sh again until the values are close to zero."
