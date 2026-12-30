#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Apply a final cfac to all sweep files of a directory, in soloiv
#
# Usage:
#   ./apply_cfac_all.sh <sweep_dir> [<cfac_file>]   # open the soloiv shell
#   ./apply_cfac_all.sh --check <sweep_dir>         # were all sweeps edited?
#
# The script needs no other file and can be shared and run on its own
# (bash 3.2 or later, soloiv, standard Unix tools). In tdr_navcorr it
# also uses lib/shell/ to mark the prompt of the shell it opens.
#
# <sweep_dir> holds the CfRadial sweep files (cfrad.*.nc) of ONE radar,
#   fore (e.g. N43RF-TM) or aft (e.g. N43RF-TS), for example one pass of
#   a flight (in tdr_navcorr: outside cases/). Run once for fore and once
#   for aft.
# <cfac_file> is a cfac in soloiv units (altitude terms in km); in
#   tdr_navcorr usually cases/<case>/archive/selected/cfac.fore or
#   cfac.aft written by ./4_select_cfac.sh. Files ending in _m (altitude
#   in m) are refused.
#   Without <cfac_file>, the script uses the cfac already in <sweep_dir>:
#   cfac.fore for fore sweeps, cfac.aft for aft sweeps (for example the
#   copy left there by an earlier run).
#
# The script
#   1. checks the sweep files (one radar, regular files, not links) and
#      the cfac file (16 terms, altitude in km, fore/aft matches);
#   2. copies the cfac into <sweep_dir> as cfac.fore or cfac.aft;
#   3. records the cfac (path, checksum, values) in
#      <sweep_dir>/cfac_applied.log;
#   4. opens a shell in <sweep_dir> with CFAC_FILES set (in tdr_navcorr,
#      with the prompt [navcorr <dir> fore|aft]); start soloiv there and
#      run the commands;
#   5. after you type `exit`, checks that every sweep file was rewritten
#      since step 4 and appends the result to cfac_applied.log.
#
# soloiv stores the cfac values in the *_correction variables of the
# files it writes, but not which file they came from; versions before
# commit c14bcbb (2026-12-29) store nothing, and then the log is the only
# record of which cfac went into VG/VR. soloiv says nothing when it does
# not read the cfac, so always check that it prints
#   Opening cfac file: cfac.fore   (or cfac.aft)
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"   # tdr_navcorr, if run from there
STARTUP_DIR="$NAV_DIR/lib/shell"          # optional: marks the prompt

# The next two functions are copies of those in lib/common.sh, so that
# this script runs on its own. Keep them the same.

# stale_sweeps <dir> <reference file>: the sweep files in <dir> that have
# not changed since <reference file> was written, one per line
stale_sweeps() {
    find "$1" -maxdepth 1 -name 'cfrad.*.nc' ! -newer "$2" | sort
}

# radar_name <dir>: radar name from the sweep file names in <dir>,
#   cfrad.<start>_to_<end>_<radar>_<scan>.nc
#   e.g. cfrad.20241008_091802.667_to_20241008_091806.646_N43RF-TM_AIR.nc
# Prints an error and returns 1 unless all files give the same name.
radar_name() {
    local names
    names="$(find "$1" -maxdepth 1 -name 'cfrad.*.nc' \
        | sed -nE 's#^.*/##; s/^cfrad\.[0-9]{8}_[0-9.]+_to_[0-9]{8}_[0-9.]+_(.+)_[^_]+\.nc$/\1/p' \
        | sort -u)"
    if [[ -z "$names" || "$names" == *$'\n'* ]]; then
        echo "Error: cannot get one radar name from the sweep file names in $1/." >&2
        echo "  found: ${names:-(none)}" >&2
        return 1
    fi
    echo "$names"
}

usage() {
    echo "Usage: $0 <sweep_dir> [<cfac_file>]"
    echo "       $0 --check <sweep_dir>"
    exit 1
}

MARKER=".cfac_apply_started"
LOG="cfac_applied.log"

# stale_report <dir>: say whether all sweeps changed since the marker
# (prints a summary; returns 1 if some did not)
stale_report() {
    local dir="$1" total old n_old
    if [[ ! -f "$dir/$MARKER" ]]; then
        echo "No apply session recorded in $dir (no $MARKER)."
        return 1
    fi
    total="$(find "$dir" -maxdepth 1 -name 'cfrad.*.nc' | wc -l | tr -d ' ')"
    old="$(stale_sweeps "$dir" "$dir/$MARKER")"
    if [[ -z "$old" ]]; then
        echo "OK: all $total sweep files rewritten since $(cat "$dir/$MARKER")."
        return 0
    fi
    n_old="$(wc -l <<< "$old" | tr -d ' ')"
    echo "NOT DONE: $n_old of $total sweep files not rewritten since $(cat "$dir/$MARKER"):"
    head -3 <<< "$old" | sed 's#^.*/#    #'
    [[ $n_old -gt 3 ]] && echo "    ..."
    return 1
}

# ------------------------------------------------------------
# --check
# ------------------------------------------------------------
if [[ "${1:-}" == --check ]]; then
    [[ $# -eq 2 && -d "$2" ]] || usage
    stale_report "$(cd "$2" && pwd)" && exit 0 || exit 1
fi
[[ $# -eq 1 || $# -eq 2 ]] || usage

if [[ -n "${NAVCORR_CASE:-}" ]]; then
    echo "Error: this is already a navcorr shell ($NAVCORR_CASE ${NAVCORR_SIDE:-})."
    echo "  Type \`exit\` first, then run this script again."
    exit 1
fi

[[ -d "$1" ]] || { echo "Error: $1 is not a directory."; exit 1; }
DIR="$(cd "$1" && pwd)"
SRC=""          # without <cfac_file>, set once the radar is known (1a)
src_note=""
if [[ $# -eq 2 ]]; then
    [[ -f "$2" ]] || { echo "Error: cfac file $2 not found."; exit 1; }
    SRC="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
fi

# The navigation-correction cases have their own script
case "$DIR/" in
    "$NAV_DIR"/cases/*)
        echo "Error: $DIR is in a case directory; use ./2_prepare_solo_edit.sh there."
        exit 1 ;;
esac

# ------------------------------------------------------------
# 1a. Sweep files: one radar, regular files
# ------------------------------------------------------------
NFILES="$(find "$DIR" -maxdepth 1 -name 'cfrad.*.nc' | wc -l | tr -d ' ')"
if [[ $NFILES -eq 0 ]]; then
    echo "Error: no sweep files (cfrad.*.nc) in $DIR."
    exit 1
fi
radar="$(radar_name "$DIR")" || exit 1
case "$radar" in
    *-TM) SIDE=fore ;;
    *-TS) SIDE=aft ;;
    *)    echo "Error: radar $radar is neither fore (-TM) nor aft (-TS)."; exit 1 ;;
esac
RADAR="${radar:0:8}"   # soloiv compares only the first 8 characters
# No <cfac_file>: use the cfac already in the sweep directory
if [[ -z "$SRC" ]]; then
    if [[ ! -f "$DIR/cfac.$SIDE" ]]; then
        echo "Error: no <cfac_file> given and no cfac.$SIDE in $DIR."
        found="$(find "$DIR" -maxdepth 1 -type f -name 'cfac*' ! -name "$LOG" \
            | sed 's#^.*/#    #' | sort)"
        if [[ -n "$found" ]]; then
            echo "  cfac files there (give one as <cfac_file>):"
            echo "$found"
        fi
        exit 1
    fi
    SRC="$DIR/cfac.$SIDE"
    src_note=" (already in the directory; no <cfac_file> given)"
    echo "No <cfac_file> given: using cfac.$SIDE in $DIR."
fi
# soloiv saves through a tmp file and a rename, which would replace a
# link by a new file and leave the original unedited
links="$(find "$DIR" -maxdepth 1 -name 'cfrad.*.nc' -type l | wc -l | tr -d ' ')"
if [[ $links -gt 0 ]]; then
    echo "Error: $links of the sweep files in $DIR are symbolic links."
    echo "  soloiv would replace each link by a new file. Copy the files there instead."
    exit 1
fi

# ------------------------------------------------------------
# 1b. cfac file: 16 terms, altitude in km, fore/aft
# ------------------------------------------------------------
case "$(basename "$SRC")" in
    *_m)
        echo "Error: $SRC ends in _m: its altitude terms are in m."
        echo "  Give soloiv the km version (in tdr_navcorr: archive/selected/cfac.$SIDE"
        echo "  from ./4_select_cfac.sh)."
        exit 1 ;;
esac
TERMS="azimuth_corr elevation_corr range_delay_corr longitude_corr latitude_corr
pressure_alt_corr radar_alt_corr ew_gndspd_corr ns_gndspd_corr vert_vel_corr
heading_corr roll_corr pitch_corr drift_corr rot_angle_corr tilt_corr"
problems="$(awk -F'=' -v terms="${TERMS//$'\n'/ }" '
    BEGIN { n = split(terms, t, /[ \n]+/); for (i = 1; i <= n; i++) want[t[i]] = 1 }
    /^[[:space:]]*$/ { next }
    { name = $1; gsub(/[ \t]/, "", name); val = $2; gsub(/[ \t\r]/, "", val)
      if (!(name in want)) { print "unknown line: " $0; next }
      if (val !~ /^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$/) {
          print "not a number: " $0; next }
      seen[name]++
      if ((name == "pressure_alt_corr" || name == "radar_alt_corr") &&
          (val + 0 > 1 || val + 0 < -1))
          print name " = " val ": over 1 km, looks like metres (soloiv needs km)" }
    END { for (k in want) {
              if (!(k in seen)) print "missing: " k
              else if (seen[k] > 1) print "twice: " k } }
' "$SRC")"
if [[ -n "$problems" ]]; then
    echo "Error: $SRC is not a cfac file for soloiv:"
    sed 's/^/    /' <<< "$problems"
    exit 1
fi
other=aft; [[ $SIDE == aft ]] && other=fore
src_name="$(basename "$SRC")"
if [[ "$src_name" == *"$other"* && "$src_name" != *"$SIDE"* ]]; then
    echo "Error: the sweeps in $DIR are $SIDE ($radar), but the cfac file is"
    echo "  named $src_name. Give the $SIDE cfac."
    exit 1
fi

# ------------------------------------------------------------
# 2. Copy the cfac into the sweep directory
# ------------------------------------------------------------
CFAC="cfac.$SIDE"
if [[ -f "$DIR/$CFAC" ]] && ! cmp -s "$SRC" "$DIR/$CFAC"; then
    echo "Error: $DIR/$CFAC exists and differs from $SRC."
    echo "  A cfac may already have been applied there (see $DIR/$LOG)."
    echo "  Move $DIR/$CFAC away first if you really mean to apply another one."
    exit 1
fi
[[ "$SRC" == "$DIR/$CFAC" ]] || cp "$SRC" "$DIR/$CFAC"

# ------------------------------------------------------------
# 3. Record what is applied
# ------------------------------------------------------------
if command -v shasum > /dev/null 2>&1; then
    sum="sha256 $(shasum -a 256 "$DIR/$CFAC" | cut -d' ' -f1)"
else
    sum="cksum $(cksum < "$DIR/$CFAC" | cut -d' ' -f1)"
fi
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
export CFAC_FILES="$RADAR > $CFAC"
{
    echo "============================================================"
    echo "Session started: $now by ${USER:-unknown} on $(hostname 2> /dev/null || echo ?)"
    echo "Directory:   $DIR"
    echo "Radar:       $radar ($SIDE), $NFILES sweep files"
    echo "cfac source: $SRC$src_note"
    echo "cfac copied: $DIR/$CFAC ($sum)"
    echo "CFAC_FILES=\"$CFAC_FILES\""
    sel="$(dirname "$SRC")/selection.txt"
    if [[ -f "$sel" ]]; then
        echo "Selection:   $(sed -n 's/^Adopted: //p' "$sel") [$(sed -n 's/^Final cfac for case //p' "$sel")]"
    fi
    echo "Values:"
    sed 's/^/    /' "$DIR/$CFAC"
} >> "$DIR/$LOG"
echo "$now" > "$DIR/$MARKER"
sleep 1   # sweeps rewritten in this second still count as newer

# ------------------------------------------------------------
# 4. Shell for soloiv
# ------------------------------------------------------------
# zsh and bash get the [navcorr ...] prompt from tdr_navcorr's startup
# files; without them (script shared on its own) or in another shell,
# an ordinary shell opens.
shell="${SHELL:-/bin/bash}"
mode="${shell##*/}"
case "$mode" in
    zsh)  [[ -f "$STARTUP_DIR/zshenv" && -f "$STARTUP_DIR/zshrc" ]] || mode=plain ;;
    bash) [[ -f "$STARTUP_DIR/bashrc" ]] || mode=plain ;;
    *)    mode=plain ;;
esac
prompt_note=""
[[ $mode == plain ]] || prompt_note=" (prompt starts with [navcorr $(basename "$DIR") $SIDE])"

cat <<EOF

Apply the final cfac to all sweeps in soloiv

    directory:  $DIR
    radar:      $radar ($SIDE), $NFILES sweep files
    cfac:       $CFAC  (from $SRC)
    CFAC_FILES="$CFAC_FILES"
    log:        $LOG

1. start soloiv from this shell$prompt_note
   and open the sweeps. It must print

       Opening cfac file: $CFAC

   If it does not, the cfac is NOT applied: quit soloiv and check.
2. Editor, "First Sweep" and "Last Sweep", then OK Do It!:

    copy VEL to VG
    remove-aircraft-motion in VG
    copy VG to VR
    copy WIDTH to SW
    copy SQI to NCP

3. close soloiv and type \`exit\`: the script then checks that every
   sweep file was rewritten and records the result in $LOG.

EOF

export NAVCORR_CASE="$(basename "$DIR")" NAVCORR_SIDE="$SIDE"
rc=0
case "$mode" in
    zsh)
        zdotdir="${TMPDIR:-/tmp}"
        zdotdir="${zdotdir%/}/tdr_navcorr_zsh.$(id -u)"
        mkdir -p -m 700 "$zdotdir"
        if [[ -L "$zdotdir" || ! -O "$zdotdir" ]]; then
            echo "Error: $zdotdir is not a directory of yours; remove it."
            exit 1
        fi
        cp "$STARTUP_DIR/zshenv" "$zdotdir/.zshenv"
        cp "$STARTUP_DIR/zshrc" "$zdotdir/.zshrc"
        (cd "$DIR" && NAVCORR_USER_ZDOTDIR="${ZDOTDIR:-}" ZDOTDIR="$zdotdir" \
            "$shell" -i) || rc=$?
        ;;
    bash)
        (cd "$DIR" && "$shell" --rcfile "$STARTUP_DIR/bashrc" -i) || rc=$?
        ;;
    plain)
        echo "(the prompt is not changed; this shell has CFAC_FILES set. Type \`exit\` when done.)"
        (cd "$DIR" && "$shell") || rc=$?
        ;;
esac

# ------------------------------------------------------------
# 5. Check and record the result
# ------------------------------------------------------------
echo ""
result="$(stale_report "$DIR" || true)"
echo "$result"
{
    echo "Session ended: $(date -u +%Y-%m-%dT%H:%M:%SZ) (shell exit status $rc)"
    echo "$result"
} >> "$DIR/$LOG"
case "$result" in
    OK:*) echo "Recorded in $DIR/$LOG" ;;
    *)    echo "Recorded in $DIR/$LOG. Run this script again and edit ALL sweeps (First Sweep to Last Sweep)."
          exit 1 ;;
esac
