#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Step 2: set up a shell for the solo step on fore/ or aft/ of a case
#
# Usage:
#   cd tdr_navcorr
#   ./2_prepare_solo_edit.sh <case> fore     # fore radar (e.g. N43RF-TM)
#   ./2_prepare_solo_edit.sh <case> aft      # aft radar  (e.g. N43RF-TS)
#
# <case> is the name of the case (its directory cases/<case>/).
# The radar name for CFAC_FILES is taken from the sweep file names in
# fore/ or aft/, so the same script works for N42RF and N43RF.
#
# A script cannot change the directory or the environment of the
# shell that runs it, so this script opens a new shell in
# cases/<case>/fore/ or aft/ with CFAC_FILES exported. Its prompt
# starts with [navcorr <case> fore] (zsh and bash; lib/shell/), so that
# the shells of different cases are not mixed up. Start solo from that
# shell. Type `exit` when done: CFAC_FILES goes away with the shell, and
# you are back in the directory you started from.
# ============================================================

usage() {
    echo "Usage: $0 <case> fore|aft"
    print_cases "$NAV_DIR"
    exit 1
}

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"

if [[ $# -ne 2 ]]; then
    usage
fi
if [[ "$2" == fore || "$2" == aft ]]; then
    CASE_ARG="$1"; DIR="$2"
elif [[ "$1" == fore || "$1" == aft ]]; then
    CASE_ARG="$2"; DIR="$1"
else
    usage
fi
CFAC="cfac.$DIR"

# A shell opened by this script exports NAVCORR_CASE. Opening another one
# inside it would leave you two `exit`s away from where you started.
if [[ -n "${NAVCORR_CASE:-}" ]]; then
    echo "Error: this is already the step-2 shell of $NAVCORR_CASE ${NAVCORR_SIDE:-}."
    echo "  Type \`exit\` first, then run this script again."
    exit 1
fi

resolve_case "$NAV_DIR" "$CASE_ARG" || exit 1
warn_old_layout "$NAV_DIR"
cd "$CASE_DIR/$DIR"

# Radar name from the sweep file names (lib/common.sh). soloiv applies a
# cfac only if a name in CFAC_FILES is part of the first 8 characters of
# the radar name (instrument_name). If none matches, it says nothing and
# uses the corrections stored in the files (none, or those of an earlier
# edit), so the name must come from the files themselves.
if ! ls cfrad.*.nc > /dev/null 2>&1; then
    echo "Error: no sweep files in cases/$CASE/$DIR/. Run ./1_prepare_swp.sh first."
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

Initial navigation correction in solo, on all sweeps in $DIR/ of case $CASE
(do this for both fore and aft):

    case:       $CASE
    directory:  $PWD
    radar:      $RADAR (from the sweep file names)
    $CFAC_MSG

1. start solo from this shell (prompt starts with [navcorr $CASE $DIR]);
   $SOLO_MSG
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

# ------------------------------------------------------------
# Open the shell, with the case and radar in its prompt
# ------------------------------------------------------------
export NAVCORR_CASE="$CASE" NAVCORR_SIDE="$DIR"
shell="${SHELL:-/bin/bash}"
case "${shell##*/}" in
    zsh)
        # zsh reads its startup files from $ZDOTDIR. Point it to a
        # directory of our own, outside the repository (macOS /etc/zshrc
        # may write there), whose .zshenv and .zshrc read yours and then
        # add the case to the prompt (lib/shell/zshenv, lib/shell/zshrc).
        zdotdir="${TMPDIR:-/tmp}"
        zdotdir="${zdotdir%/}/tdr_navcorr_zsh.$(id -u)"
        mkdir -p -m 700 "$zdotdir"
        if [[ -L "$zdotdir" || ! -O "$zdotdir" ]]; then
            echo "Error: $zdotdir is not a directory of yours; remove it."
            exit 1
        fi
        cp "$NAV_DIR/lib/shell/zshenv" "$zdotdir/.zshenv"
        cp "$NAV_DIR/lib/shell/zshrc" "$zdotdir/.zshrc"
        export NAVCORR_USER_ZDOTDIR="${ZDOTDIR:-}"
        export ZDOTDIR="$zdotdir"
        exec "$shell" -i
        ;;
    bash)
        exec "$shell" --rcfile "$NAV_DIR/lib/shell/bashrc" -i
        ;;
    *)
        echo "(the prompt is not changed in ${shell##*/}; NAVCORR_CASE=$CASE is set)"
        exec "$shell"
        ;;
esac
