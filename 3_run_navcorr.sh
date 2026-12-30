#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# One round of navigation correction (navcorr_guide_doc.pdf,
# "Main Navigation Correction") for one case
#
# Usage:
#   cd tdr_navcorr
#   ./3_run_navcorr.sh <case>          # after the soloiv step on fore/ and aft/
#   ./3_run_navcorr.sh <case> --force  # skip the "all sweeps re-edited in
#                                      #   soloiv?" check
#
# <case> is the name of the case (its directory cases/<case>/). All the
# paths below are in that directory, where the script runs.
#
# Steps:
#   1. RadxConvert swp/ -> cfradial/, with the cfac applied in soloiv
#      for this round (sum of the previous rounds; zero in round 1)
#      written to the *_correction variables
#   2. readnetcdf_DBZ_VR -> cfradial/N.txt
#   3. cns_eldo_cai DATA_cns_run -> corrections/cfac.aft, cfac.fore
#      Stop if a sweep has more in-situ points than cns_eldo_cai can hold
#      (500, or $CNS_INSITU_MAX for a build with larger arrays): its
#      corrections are then wrong (docs/why_period_matters.md)
#   4. archive/cfac.aftN, cfac.foreN   (this round's values, drift_corr
#                                       sign flipped for soloiv)
#      archive/cfac.*N_total_m         (sum of all rounds so far,
#                                       altitude terms in m)
#      aft/cfac.aft, fore/cfac.fore    (same sum, altitude terms in km,
#                                       to export to soloiv)
#      archive/correctionsN/           (the rest of corrections/)
#      archive/versions.txt            (versions of the tools, appended)
#   5. plot_cfac.py -> archive/cfac_convergence.png
#
# Then in soloiv, for each of fore/ and aft/:
#   ./2_prepare_solo_edit.sh <case> fore   (or aft), start soloiv from the
#   new shell, copy VEL to VG / remove-aircraft-motion in VG /
#   copy VG to VR, then type `exit`
# and run this script again until the values are close to zero.
# Then choose the final cfac with ./4_select_cfac.sh <case>.
#
# The tools (cns_eldo_cai, readnetcdf_DBZ_VR, params/, plot_cfac.py) are
# taken from the tdr_navcorr directory. DATA_cns_run names its
# directories relative to the case directory (see lib/common.sh).
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"

usage() {
    echo "Usage: $0 <case> [--force]"
    print_cases "$NAV_DIR"
    exit 1
}
FORCE=0
CASE_ARG=""
for a in "$@"; do
    case "$a" in
        --force) FORCE=1 ;;
        -*)      usage ;;
        *)       if [[ -n "$CASE_ARG" ]]; then usage; fi
                 CASE_ARG="$a" ;;
    esac
done
if [[ -z "$CASE_ARG" ]]; then usage; fi
resolve_case "$NAV_DIR" "$CASE_ARG" || exit 1
warn_old_layout "$NAV_DIR"
cd "$CASE_DIR"

if ! ls swp/cfrad.*.nc > /dev/null 2>&1; then
    echo "Error: no sweep files in cases/$CASE/swp/. Run ./1_prepare_swp.sh first."
    exit 1
fi
if [[ ! -f DATA_cns_run ]]; then
    echo "Error: cases/$CASE/DATA_cns_run not found. Run ./1_prepare_swp.sh first."
    exit 1
fi
for p in readnetcdf_DBZ_VR cns_eldo_cai; do
    if [[ ! -x "$NAV_DIR/$p" ]]; then
        echo "Error: $NAV_DIR/$p not found: link it to the Airborne-Radar-QC"
        echo "  program (see docs/user_guide.md, section 3)."
        exit 1
    fi
done

# Round number = previous rounds in archive/ + 1
PREV="$(last_round archive)"
N=$((PREV + 1))
migrate_total_names archive

# The sums below assume the swp files were re-edited in solo with the
# previous cfac. Stop unless every sweep file, fore and aft, changed
# since the last round: a radar left out would get the same correction
# added to its total twice.
if [[ $PREV -ge 1 && $FORCE -eq 0 ]]; then
    stale=0
    for dir in fore aft; do
        ref="archive/cfac.$dir$PREV"
        total="$(find "$dir" -maxdepth 1 -name 'cfrad.*.nc' | wc -l | tr -d ' ')"
        old="$(stale_sweeps "$dir" "$ref")"
        if [[ -n "$old" ]]; then
            n_old="$(wc -l <<< "$old" | tr -d ' ')"
            echo "Error: $n_old of $total sweep files in cases/$CASE/$dir/ not changed since round $PREV:"
            head -3 <<< "$old" | sed 's/^/    /'
            [[ $n_old -gt 3 ]] && echo "    ..."
            echo "  Apply $dir/cfac.$dir in solo to all sweeps: ./2_prepare_solo_edit.sh $CASE $dir"
            stale=1
        fi
    done
    if [[ $stale -eq 1 ]]; then
        echo "(or use --force to skip this check)"
        exit 1
    fi
fi
echo "Case $CASE (cases/$CASE/), round $N"

# ------------------------------------------------------------
# 1. swp -> CfRadial
# ------------------------------------------------------------
# cns_eldo_cai applies the *_correction values of the files to the
# aircraft attitude and position, so they must hold the cfac that soloiv
# applied when it rebuilt VR: the sum of the previous rounds (zero in
# round 1), altitude terms in m. soloiv stores it with the altitude terms
# in km (nothing before its commit c14bcbb, 2026-12-29). So RadxConvert
# reads the sum in m from the cfac file and writes it unchanged (m, deg)
# to *_correction, in place of the values that soloiv stored.
if [[ $PREV -ge 1 ]]; then
    cfac_fore="archive/cfac.fore${PREV}_total_m"
    cfac_aft="archive/cfac.aft${PREV}_total_m"
else
    cfac_fore="$NAV_DIR/params/cfac.zero"
    cfac_aft="$NAV_DIR/params/cfac.zero"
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
    if [[ "$cfac" != /* ]]; then cfac="$CASE_DIR/$cfac"; fi
    sed "s#^georeference_corrections_path = .*#georeference_corrections_path = \"${cfac}\";#" \
        "$NAV_DIR/params/RadxConvert_cfradial_cfac0.params" > corrections/RadxConvert.params
    RadxConvert -params corrections/RadxConvert.params -outdir ./cfradial \
        -f "$@" >> corrections/RadxConvert.log 2>&1 || {
        echo "Error: RadxConvert failed, see corrections/RadxConvert.log"
        exit 1
    }
}
echo "Converting sweep files to CfRadial..."
echo "  fore: corrections from ${cfac_fore#"$NAV_DIR"/}"
echo "  aft:  corrections from ${cfac_aft#"$NAV_DIR"/}"
fore_files=(swp/cfrad.*-TM_*.nc)
aft_files=(swp/cfrad.*-TS_*.nc)
[[ -e "${fore_files[0]}" ]] && to_cfradial "$cfac_fore" "${fore_files[@]}"
[[ -e "${aft_files[0]}" ]] && to_cfradial "$cfac_aft" "${aft_files[@]}"

# Every file must hold the fields that readnetcdf_DBZ_VR reads (of any
# type), or it stops at that file and still exits with status 0.
echo "Checking the fields DBZ VR SW NCP in cfradial/..."
missing=""
for f in cfradial/cfrad.*.nc; do
    header="$(ncdump -h "$f")"
    for v in DBZ VR SW NCP; do
        if ! grep -qE "^[[:space:]]+[a-z0-9_]+ ${v}\(" <<< "$header"; then
            missing+="    $(basename "$f"): $v"$'\n'
        fi
    done
done
if [[ -n "$missing" ]]; then
    n_missing="$(printf '%s' "$missing" | wc -l | tr -d ' ')"
    echo "Error: $n_missing field(s) missing in the sweep files:"
    printf '%s' "$missing" | head -5
    if [[ $n_missing -gt 5 ]]; then echo "    ..."; fi
    echo "Do the solo step on all sweeps: ./2_prepare_solo_edit.sh $CASE fore (and aft)."
    exit 1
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
(cd cfradial && "$NAV_DIR/readnetcdf_DBZ_VR" filelist > readnetcdf.log 2>&1) || {
    echo "Error: readnetcdf_DBZ_VR failed, see cases/$CASE/cfradial/readnetcdf.log"
    exit 1
}
# readnetcdf_DBZ_VR exits with status 0 even when it stops at an error,
# so check that it wrote one non-empty text file per CfRadial file.
n_txt=0
for i in $(seq 1 "$NUMFILES"); do
    if [[ -s "cfradial/$i.txt" ]]; then n_txt=$((n_txt + 1)); fi
done
if [[ $n_txt -ne $NUMFILES ]]; then
    echo "Error: readnetcdf_DBZ_VR wrote $n_txt of $NUMFILES text files,"
    echo "see cases/$CASE/cfradial/readnetcdf.log"
    exit 1
fi

# keep line 3 of DATA_cns_run (number of files) in step with cfradial/
# (no sed -i: its syntax differs between macOS and Linux)
sed -E "3s/^[[:space:]]*[0-9A-Z_]+/${NUMFILES}/" DATA_cns_run > DATA_cns_run.tmp
mv DATA_cns_run.tmp DATA_cns_run

# ------------------------------------------------------------
# 3. Navigation correction
# ------------------------------------------------------------
echo "Running cns_eldo_cai..."
# in the case directory: DATA_cns_run names ./corrections and ./cfradial
"$NAV_DIR/cns_eldo_cai" DATA_cns_run > corrections/cns_eldo_cai.log 2>&1 || {
    echo "Error: cns_eldo_cai failed, see cases/$CASE/corrections/cns_eldo_cai.log"
    exit 1
}

# Past 500 in-situ points in a sweep, cns_eldo_cai overwrites its own
# variables and its corrections are wrong (lib/common.sh,
# insitu_overflow). Stop before this round is archived or added to the
# sums. CNS_INSITU_MAX: the array size of a cns_eldo_cai rebuilt with
# larger arrays.
INSITU_MAX="${CNS_INSITU_MAX:-500}"
if [[ ! "$INSITU_MAX" =~ ^[0-9]+$ ]]; then
    echo "Error: CNS_INSITU_MAX must be a whole number (got '$INSITU_MAX')."
    exit 1
fi
read -r n_sweeps n_over n_top t_top r_top \
    <<< "$(insitu_overflow corrections/cns_eldo_cai.log "$INSITU_MAX")"
if [[ $n_sweeps -eq 0 ]]; then
    echo "Warning: no dVINSITU_npts lines in corrections/cns_eldo_cai.log;"
    echo "  could not check the in-situ point counts."
elif [[ $n_over -gt 0 ]]; then
    echo "Error: in $n_over of $n_sweeps sweeps, cns_eldo_cai found more than $INSITU_MAX"
    echo "  in-situ points (largest: $n_top, $r_top sweep at $t_top UTC)."
    echo "  It keeps only $INSITU_MAX per sweep; past that it overwrites its own variables,"
    echo "  so the corrections of this round are wrong."
    echo "  Nothing was archived for round $N."
    echo "  These points are echoes within 5 km of the aircraft, at flight level."
    echo "  Choose a calibration leg in clear air (docs/why_period_matters.md), or use"
    echo "  a cns_eldo_cai built with larger arrays and set CNS_INSITU_MAX to their size."
    echo "  Log: cases/$CASE/corrections/cns_eldo_cai.log"
    exit 1
else
    echo "  in-situ points per sweep: at most $n_top (limit $INSITU_MAX)"
fi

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
# corrections/ is cleared next round: keep the rest of it (CORNAV_E_*,
# SIS_E_*, SURF_E_*, cfac.* as cns_eldo_cai wrote them, RadxConvert log
# and params)
mkdir -p "archive/corrections$N"
for f in corrections/*; do
    if [[ "$(basename "$f")" != cns_eldo_cai.log ]]; then
        cp -R "$f" "archive/corrections$N/"
    fi
done
record_versions "$NAV_DIR" "round $N (3_run_navcorr.sh)" >> archive/versions.txt

add_cfac() {  # add_cfac <previous total or ""> <this round> <output>
    awk -F'=' '
        FILENAME == ARGV[1] { prev[$1] = $2; next }
        { printf "%s= %8.3f\n", $1, $2 + prev[$1] }
    ' "${1:-/dev/null}" "$2" > "$3.tmp" && mv "$3.tmp" "$3"
}
# The sums are kept in archive/ in the units cns_eldo_cai writes
# (pressure_alt_corr in m), which is also what step 1 needs.
# The "_m" in the name marks the altitude terms in m.
prev_fore=""; prev_aft=""
if [[ $PREV -ge 1 ]]; then
    prev_fore="archive/cfac.fore${PREV}_total_m"
    prev_aft="archive/cfac.aft${PREV}_total_m"
fi
add_cfac "$prev_fore" "archive/cfac.fore$N" "archive/cfac.fore${N}_total_m"
add_cfac "$prev_aft"  "archive/cfac.aft$N"  "archive/cfac.aft${N}_total_m"

# soloiv (as solo and Radx) takes pressure_alt_corr and radar_alt_corr
# in km (DORADE correction block); cns_eldo_cai writes them in m.
# Convert them for the cfac files given to soloiv (lib/common.sh).
to_soloiv_cfac "archive/cfac.fore${N}_total_m" fore/cfac.fore
to_soloiv_cfac "archive/cfac.aft${N}_total_m"  aft/cfac.aft

echo ""
echo "Case $CASE, round $N corrections (cases/$CASE/archive/cfac.*$N):"
paste "archive/cfac.fore$N" "archive/cfac.aft$N" | awk -F'\t' '{printf "  fore: %-32s aft: %s\n", $1, $2}'
echo ""
echo "Cumulative cfac (in cases/$CASE/):"
echo "  archive/cfac.fore${N}_total_m, archive/cfac.aft${N}_total_m (m);"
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
elif MPLBACKEND=Agg "$plot_py" "$NAV_DIR/plot_cfac.py" archive "$plot_png" > /dev/null; then
    echo "Convergence plot: cases/$CASE/$plot_png"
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
echo "  fore: ./2_prepare_solo_edit.sh $CASE fore   (start soloiv from the new shell)"
echo "  aft:  ./2_prepare_solo_edit.sh $CASE aft"
echo "  copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR, then exit"
echo "then ./3_run_navcorr.sh $CASE again until the values are close to zero,"
echo "and choose the final cfac with ./4_select_cfac.sh $CASE."
echo "------------------------------------------------------------"
