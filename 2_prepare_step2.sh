#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Step 2: set up a shell for the solo step on fore/ or aft/
#
# Usage:
#   cd tdr_navcorr
#   ./2_prepare_step2.sh fore     # fore radar (N43RF-TM)
#   ./2_prepare_step2.sh aft      # aft radar  (N43RF-TS)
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
    fore) DIR=fore; RADAR=N43RF-TM ;;
    aft)  DIR=aft;  RADAR=N43RF-TS ;;
    *)    usage ;;
esac
CFAC="cfac.$DIR"

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$NAV_DIR/$DIR"

# soloiv stops ("Unable to open cfac.fore") if CFAC_FILES names a file
# that does not exist. In round 1 there is no cfac file yet
# (./3_run_navcorr.sh writes it), so leave CFAC_FILES unset then; also
# unset any value inherited from the calling shell.
if [[ -f "$CFAC" ]]; then
    export CFAC_FILES="$RADAR > $CFAC"
    CFAC_MSG="CFAC_FILES=\"$CFAC_FILES\""
    SOLO_MSG="it should print \"Opening cfac file: $CFAC\""
else
    unset CFAC_FILES
    CFAC_MSG="CFAC_FILES not set ($DIR/$CFAC not found: round 1)"
    SOLO_MSG="no cfac file is applied in round 1"
fi

cat <<EOF

Initial navigation correction in solo, on all sweeps in $DIR/
(do this for both fore and aft):

    directory:  $PWD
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
