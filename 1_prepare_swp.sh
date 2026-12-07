#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Prepare the navcorr directory for one ~10-minute period
# (layout follows navcorr_guide_doc.pdf)
#
# Usage:
#   cd tdr_navcorr
#   ./prepare_swp.sh configs/<case>.sh
#
#   swp/      DORADE sweep files of the period (from Sigmet RAW)
#   fore/     symlinks to the fore sweeps (N43RF-TM)
#   aft/      symlinks to the aft sweeps  (N43RF-TS)
#   DATA_cns_run  from params/DATA_cns_template (date, time, origin)
#
# Next: initial correction in solo, then ./run_navcorr.sh
# ============================================================

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <config_file>"
    exit 1
fi
CONFIG="$1"
if [[ ! -f "$CONFIG" ]]; then
    echo "Error: Config file not found: $CONFIG"
    exit 1
fi

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG="$(cd "$(dirname "$CONFIG")" && pwd)/$(basename "$CONFIG")"
cd "$NAV_DIR"

# shellcheck source=/dev/null
source "$CONFIG"
: "${CASE:?CASE not set in config}"
: "${START_TIME:?START_TIME not set in config}"
: "${END_TIME:?END_TIME not set in config}"
: "${LAT_ORIGIN:?LAT_ORIGIN not set in config}"
: "${LON_ORIGIN:?LON_ORIGIN not set in config}"
if [[ -z "${RAW_DIRS+x}" || ${#RAW_DIRS[@]} -eq 0 ]]; then
    echo "Error: RAW_DIRS not set in config"
    exit 1
fi

t0="${START_TIME//[^0-9]/}"
t1="${END_TIME//[^0-9]/}"
if [[ ${#t0} -ne 14 || ${#t1} -ne 14 ]]; then
    echo "Error: START_TIME/END_TIME must look like 'YYYY-MM-DD hh:mm:ss'"
    exit 1
fi

# Refuse to overwrite a period that is already being worked on
for d in swp archive; do
    if [[ -d "$d" && -n "$(ls -A "$d")" ]]; then
        echo "Error: $d/ is not empty. Save what you need, then clear it:"
        echo "  rm -rf swp/* fore/* aft/* archive/* corrections/* cfradial/*"
        exit 1
    fi
done

# ------------------------------------------------------------
# Select Sigmet RAW files in the window (time from file name,
# e.g. 3TM241008091844.RAW8KRZ -> 2024-10-08 09:18:44)
# ------------------------------------------------------------
files=()
for d in "${RAW_DIRS[@]}"; do
    for f in "$d"/*; do
        name="$(basename "$f")"
        if [[ "$name" =~ T[A-Z]([0-9]{12})\. ]]; then
            t="20${BASH_REMATCH[1]}"
            if [[ ! "$t" < "$t0" && ! "$t" > "$t1" ]]; then
                files+=("$f")
            fi
        fi
    done
done
if [[ ${#files[@]} -eq 0 ]]; then
    echo "Error: no raw files between $START_TIME and $END_TIME"
    exit 1
fi
echo "Case: $CASE"
echo "Window: $START_TIME - $END_TIME (${#files[@]} raw files)"

# ------------------------------------------------------------
# Sigmet RAW -> DORADE sweep files in swp/
# ------------------------------------------------------------
mkdir -p swp fore aft archive corrections cfradial
echo "Converting to DORADE sweep files..."
RadxConvert -dorade -outdir ./swp -f "${files[@]}" > swp/RadxConvert.log 2>&1 || {
    echo "Error: RadxConvert failed, see swp/RadxConvert.log"
    exit 1
}
# RadxConvert writes into swp/YYYYMMDD/: flatten
find swp -mindepth 2 -type f -name 'swp.*' -exec mv {} swp/ \;
find swp -mindepth 1 -type d -empty -delete
mv swp/RadxConvert.log corrections/RadxConvert_swp.log

# ------------------------------------------------------------
# fore/ aft/ symlinks
# ------------------------------------------------------------
nfore=0; naft=0
for f in swp/swp.*; do
    name="$(basename "$f")"
    case "$name" in
        *-TM.*) ln -s "../swp/$name" "fore/$name"; nfore=$((nfore + 1)) ;;
        *-TS.*) ln -s "../swp/$name" "aft/$name";  naft=$((naft + 1)) ;;
    esac
done
NUMFILES=$(ls swp/swp.* | wc -l | tr -d ' ')
echo "Sweep files: $NUMFILES (fore $nfore, aft $naft)"

# ------------------------------------------------------------
# DATA_cns_run
# ------------------------------------------------------------
sed -e "s/^NUMFILES /${NUMFILES} /" \
    -e "s/^DD MM YYYY /${t0:6:2} ${t0:4:2} ${t0:0:4} /" \
    -e "s/^HHMMSS_START HHMMSS_STOP /${t0:8:6} ${t1:8:6} /" \
    -e "s/^LAT_ORIGIN LON_ORIGIN /${LAT_ORIGIN} ${LON_ORIGIN} /" \
    params/DATA_cns_template > DATA_cns_run
cp "$CONFIG" archive/config.sh

cat <<EOF
Step 1: Completed.
    Check the sweep files in swp/ (and fore/ aft/) for the period

Step 2: initial navigation correction in solo, on all sweeps in fore/ and aft/:
    copy VEL to VG
    remove-aircraft-motion in VG
    copy VG to VR
    copy WIDTH to SW
    copy SQI to NCP

Step 3: run:  ./run_navcorr.sh
EOF
