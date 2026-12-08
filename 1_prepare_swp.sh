#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Prepare the navcorr directory for one ~10-minute period
# (layout follows navcorr_guide_doc.pdf)
#
# Usage:
#   cd tdr_navcorr
#   ./1_prepare_swp.sh configs/<case>.sh
#
#   fore/     CfRadial sweep files of the fore radar (N43RF-TM)
#   aft/      CfRadial sweep files of the aft radar  (N43RF-TS)
#   swp/      symlinks to all sweep files in fore/ and aft/
#             (read by 3_run_navcorr.sh)
#   DATA_cns_run  from params/DATA_cns_template (date, time, origin)
#   archive/config.sh, archive/RadxConvert_swp.log, archive/versions.txt
#
# The sweep files are CfRadial (CfRadial1), one file per sweep. soloiv
# (branch fix/issue-25-editor-bugs or later) writes an edit back to the
# same file in the same format. It saves through a tmp file and a rename,
# which would replace a symlink with a new file, so the files themselves
# are in fore/ and aft/, where soloiv edits them, and swp/ only links to
# them.
#
# Next: initial correction in soloiv (./2_prepare_step2.sh fore, then
# aft), then ./3_run_navcorr.sh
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
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"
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
if [[ ! "$t1" > "$t0" ]]; then
    echo "Error: END_TIME must be after START_TIME"
    exit 1
fi
# cns_eldo_cai takes the time window as HHMMSS of the start date. A ray
# after 0 UTC gets 240000 added, so a window that crosses 0 UTC ends at
# HHMMSS + 240000 (e.g. 23:55:00-00:05:00 -> 235500 240500).
hms_start="${t0:8:6}"
hms_stop="${t1:8:6}"
if [[ "${t1:0:8}" != "${t0:0:8}" ]]; then
    if [[ ! "$hms_stop" < "$hms_start" ]]; then
        echo "Error: the window is longer than 24 hours"
        exit 1
    fi
    hms_stop=$((10#$hms_stop + 240000))
    echo "Window crosses 0 UTC: HHMMSS_STOP written as $hms_stop"
fi

# Refuse to overwrite a period that is already being worked on
for d in swp fore aft archive; do
    if [[ -d "$d" && -n "$(ls -A "$d")" ]]; then
        echo "Error: $d/ is not empty. Save archive/ if you need it"
        echo "(cp -R archive path/to/results/<case>), then clear the working"
        echo "directories with ./start_over.sh"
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
# Sigmet RAW -> CfRadial sweep files in fore/ and aft/
# ------------------------------------------------------------
mkdir -p swp fore aft archive corrections cfradial
tmpdir="$(mktemp -d "$NAV_DIR/swp/.convert.XXXXXX")"
echo "Converting to CfRadial sweep files..."
# The log goes to archive/: corrections/ is cleared every round.
RadxConvert -cfradial -outdir "$tmpdir" -f "${files[@]}" \
    > archive/RadxConvert_swp.log 2>&1 || {
    echo "Error: RadxConvert failed, see archive/RadxConvert_swp.log"
    rm -rf "$tmpdir"
    exit 1
}

# RadxConvert writes into YYYYMMDD/ subdirectories. Move the files to
# fore/ or aft/ by radar name, and link them into swp/.
nfore=0; naft=0; nother=0
while IFS= read -r f; do
    name="$(basename "$f")"
    case "$name" in
        *-TM_*) dir=fore; nfore=$((nfore + 1)) ;;
        *-TS_*) dir=aft;  naft=$((naft + 1)) ;;
        *)      echo "Warning: neither fore nor aft, skipped: $name"
                nother=$((nother + 1)); continue ;;
    esac
    mv "$f" "$dir/$name"
    ln -s "../$dir/$name" "swp/$name"
done < <(find "$tmpdir" -type f -name 'cfrad.*.nc' | sort)
rm -rf "$tmpdir"

NUMFILES=$((nfore + naft))
if [[ $NUMFILES -eq 0 ]]; then
    echo "Error: RadxConvert wrote no sweep files, see archive/RadxConvert_swp.log"
    exit 1
fi
echo "Sweep files: $NUMFILES (fore $nfore, aft $naft)"
if [[ $NUMFILES -ne ${#files[@]} ]]; then
    echo "Warning: ${#files[@]} raw files but $NUMFILES sweep files"
fi

# ------------------------------------------------------------
# DATA_cns_run
# ------------------------------------------------------------
sed -e "s/^NUMFILES /${NUMFILES} /" \
    -e "s/^DD MM YYYY /${t0:6:2} ${t0:4:2} ${t0:0:4} /" \
    -e "s/^HHMMSS_START HHMMSS_STOP /${hms_start} ${hms_stop} /" \
    -e "s/^LAT_ORIGIN LON_ORIGIN /${LAT_ORIGIN} ${LON_ORIGIN} /" \
    params/DATA_cns_template > DATA_cns_run
cp "$CONFIG" archive/config.sh
record_versions "$NAV_DIR" "step 1 (1_prepare_swp.sh)" >> archive/versions.txt

cat <<EOF
Step 1: Completed.
    Check the sweep files in fore/ and aft/ for the period

Step 2: initial navigation correction in soloiv, on all sweeps in fore/ and aft/.
    Run ./2_prepare_step2.sh fore (then aft), start soloiv from the new
    shell, and run:
    copy VEL to VG
    remove-aircraft-motion in VG
    copy VG to VR
    copy WIDTH to SW
    copy SQI to NCP

Step 3: run:  ./3_run_navcorr.sh
EOF
