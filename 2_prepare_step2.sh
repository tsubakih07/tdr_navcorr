#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Step 2: set up a shell for the solo step on fore/ or aft/
#
# Usage:
#   cd tdr_navcorr
#   ./2_prepare_step2.sh fore     # fore radar (e.g. N43RF-TM)
#   ./2_prepare_step2.sh aft      # aft radar  (e.g. N43RF-TS)
#
# The radar name for CFAC_FILES is taken from the sweep file names in
# fore/ or aft/, so the same script works for N42RF and N43RF.
#
# A script cannot change the directory or the environment of the
# shell that runs it, so this script opens a new shell in fore/ or
# aft/ with CFAC_FILES exported. Start solo from that shell. Type
# `exit` when done: CFAC_FILES goes away with the shell, and you are
# back in the directory you started from.
# ============================================================

usage() {
    echo "Usage: $0 fore|aft"
    exit 1
}

if [[ $# -ne 1 ]]; then
    usage
fi

case "$1" in
    fore|aft) DIR="$1" ;;
    *)        usage ;;
esac
CFAC="cfac.$DIR"

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"
cd "$NAV_DIR/$DIR"

# Radar name from the sweep file names (lib/common.sh). soloiv applies a
# cfac only if a name in CFAC_FILES is part of the first 8 characters of
# the radar name (instrument_name). If none matches, it applies no cfac
# and says nothing, so the name must come from the files themselves.
if ! ls cfrad.*.nc > /dev/null 2>&1; then
    echo "Error: no sweep files in $DIR/. Run ./1_prepare_swp.sh first."
    exit 1
fi
radar="$(radar_name .)" || exit 1
RADAR="${radar:0:8}"   # soloiv compares only the first 8 characters

# soloiv stops ("Unable to open cfac.fore") if CFAC_FILES names a file
# that does not exist. In round 1 there is no cfac file yet
# (./3_run_navcorr.sh writes it), so leave CFAC_FILES unset then; also
# unset any value inherited from the calling shell.
if [[ -f "$CFAC" ]]; then
    export CFAC_FILES="$RADAR > $CFAC"
    CFAC_MSG="CFAC_FILES=\"$CFAC_FILES\""
    SOLO_MSG="check that it prints

       Opening cfac file: $CFAC

   when the sweeps are read. If it does not, the cfac is NOT applied
   (soloiv says nothing when the radar name in CFAC_FILES does not
   match the files): quit solo and check the radar name ($RADAR)."
else
    unset CFAC_FILES
    CFAC_MSG="CFAC_FILES not set ($DIR/$CFAC not found: round 1)"
    SOLO_MSG="no cfac file is applied in round 1"
fi

cat <<EOF

Initial navigation correction in solo, on all sweeps in $DIR/
(do this for both fore and aft):

    directory:  $PWD
    radar:      $RADAR (from the sweep file names)
    $CFAC_MSG

1. start solo from this shell; $SOLO_MSG
2. open all sweeps in solo
3. run these commands on all sweeps ("First Sweep" to "Last Sweep")
   (run first three commands after Round 1)

    copy VEL to VG
    remove-aircraft-motion in VG
    copy VG to VR
    copy WIDTH to SW
    copy SQI to NCP

4. type \`exit\` to leave this shell (CFAC_FILES is unset with it)

EOF

exec "${SHELL:-/bin/bash}"
