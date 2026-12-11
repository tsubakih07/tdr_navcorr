# shellcheck shell=bash
# Rebuilding VR with HawkEdit (LROSE) from the command line. Sourced, not run.
#
# This replaces the soloiv step of the navigation correction guide,
#   copy VEL to VG / remove-aircraft-motion in VG / copy VG to VR
#   copy WIDTH to SW / copy SQI to NCP
# with the cfac of the round applied. HawkEdit (lrose-core 20261006 and
# later) runs a script on a list of files without opening a window when it
# is started without -i:
#   HawkEdit -f <files> -script <script> -outdir <dir>
# Its REMOVE_AIRCRAFT_MOTION(field, nyquist, SoloII) with SoloII = true
# computes the beam angles with Solo's radar_angles and the correction
# factors (cfac) stored in the file, as soloiv does with CFAC_FILES, and
# folds the result into the Nyquist interval as Solo does. On the 259
# sweeps of case 20241008I1_C1 it gives the VR of soloiv to within one
# 0.01 m/s step (docs/hawkedit_verification.md).
#
# Three things about HawkEdit 20261006 that the steps below work around:
#   - From the command line it edits all the files only if they are in
#     YYYYMMDD/ subdirectories; otherwise it edits the first file only.
#   - "VR = VG" does not make VR when VG is made in the same script, so the
#     script (lib/hawkedit/navcorr_vr.js) computes VR from VEL directly.
#   - It writes every field as 32-bit floats; readnetcdf_DBZ_VR reads only
#     16-bit integers. RadxConvert writes them back with the scale and
#     offset of the Sigmet-derived fields (params/RadxConvert_hawkedit_out.params).

# hawkedit_bin: path of HawkEdit, $HAWKEDIT if set, else HawkEdit on the PATH
hawkedit_bin() {
    local b="${HAWKEDIT:-}"
    if [[ -z "$b" ]]; then b="$(command -v HawkEdit || true)"; fi
    if [[ -z "$b" || ! -x "$b" ]]; then
        echo "Error: HawkEdit not found. It comes with LROSE (lrose-core);" >&2
        echo "  put its bin directory on the PATH or set HAWKEDIT=/path/to/HawkEdit." >&2
        return 1
    fi
    echo "$b"
}

# run_with_timeout <seconds> <command...>: run the command, kill it after
# <seconds>. Returns its exit status, or 124 if it was killed. (macOS has no
# timeout command.) HawkEdit shows a message box on some errors; without a
# window it would wait there for ever.
run_with_timeout() {
    local secs="$1" pid waited=0 status
    shift
    "$@" &
    pid=$!
    while kill -0 "$pid" 2> /dev/null; do
        if [[ $waited -ge $secs ]]; then
            kill "$pid" 2> /dev/null || true
            sleep 2
            kill -9 "$pid" 2> /dev/null || true
            wait "$pid" 2> /dev/null || true
            return 124
        fi
        sleep 1
        waited=$((waited + 1))
    done
    wait "$pid" && status=0 || status=$?
    return "$status"
}

# count_sweeps <dir> [<dir>...]: number of cfrad.*.nc files in them
count_sweeps() {
    local d n=0
    for d in "$@"; do
        n=$((n + $(find "$d" -maxdepth 1 -name 'cfrad.*.nc' | wc -l)))
    done
    echo "$n"
}

# hawkedit_rebuild_vr <nav dir> <sweep dir> <cfac file> <work dir> <output dir>
#
# Rebuilds VR, SW and NCP of every sweep file in <sweep dir> with the cfac
# in <cfac file> applied, and writes the sweep files to <output dir>, which
# is made anew. The files in <sweep dir> are not changed. <work dir> is made
# anew and removed at the end; after an error it is kept, with the logs.
#   1. RadxConvert <sweep dir> -> <work dir>/in/YYYYMMDD/, with the cfac
#      written to the *_correction variables, and without VG, VR, SW, NCP
#   2. HawkEdit (lib/hawkedit/navcorr_vr.js) -> <work dir>/out/
#   3. check: one file per sweep, each with VR, SW and NCP
#   4. RadxConvert <work dir>/out -> <output dir>, 16-bit fields, with the cfac
# HAWKEDIT_QPA (default offscreen) is the Qt platform HawkEdit runs with;
# HAWKEDIT_TIMEOUT (default 1800 s) is how long it may take.
hawkedit_rebuild_vr() {
    local nav="$1" in="$2" cfac="$3" work="$4" out="$5"
    local he n_in n f v header missing="" status
    he="$(hawkedit_bin)" || return 1
    for f in "$in" "$work" "$out"; do
        if [[ "$f" != /* ]]; then
            echo "Error: hawkedit_rebuild_vr needs absolute paths ($f)." >&2
            return 1
        fi
    done
    if [[ "$cfac" != /* ]]; then cfac="$PWD/$cfac"; fi
    if [[ ! -f "$cfac" ]]; then
        echo "Error: cfac file $cfac not found." >&2
        return 1
    fi
    n_in="$(count_sweeps "$in")"
    if [[ $n_in -eq 0 ]]; then
        echo "Error: no sweep files in $in/." >&2
        return 1
    fi

    rm -rf "$work"
    mkdir -p "$work/in" "$work/out"

    # 1. input to HawkEdit: cfac in the *_correction variables, in YYYYMMDD/
    sed "s#^georeference_corrections_path = .*#georeference_corrections_path = \"${cfac}\";#" \
        "$nav/params/RadxConvert_hawkedit_in.params" > "$work/in.params"
    if ! RadxConvert -params "$work/in.params" -outdir "$work/in" \
            -f "$in"/cfrad.*.nc > "$work/RadxConvert_in.log" 2>&1; then
        echo "Error: RadxConvert failed, see $work/RadxConvert_in.log" >&2
        return 1
    fi
    n="$(count_sweeps "$work"/in/*/)"
    if [[ $n -ne $n_in ]]; then
        echo "Error: RadxConvert wrote $n of $n_in sweep files, see $work/RadxConvert_in.log" >&2
        return 1
    fi

    # 2. HawkEdit, without a window (absolute paths: HawkEdit looks for the
    #    other files two directories above the first one)
    run_with_timeout "${HAWKEDIT_TIMEOUT:-1800}" \
        env QT_QPA_PLATFORM="${HAWKEDIT_QPA:-offscreen}" "$he" \
        -f "$work"/in/*/cfrad.*.nc \
        -script "$nav/lib/hawkedit/navcorr_vr.js" \
        -outdir "$work/out" > "$work/HawkEdit.log" 2>&1 && status=0 || status=$?
    if [[ $status -eq 124 ]]; then
        echo "Error: HawkEdit did not finish in ${HAWKEDIT_TIMEOUT:-1800} s and was stopped," >&2
        echo "  see $work/HawkEdit.log" >&2
        return 1
    elif [[ $status -ne 0 ]]; then
        echo "Error: HawkEdit failed (exit status $status), see $work/HawkEdit.log" >&2
        if grep -q "platform plugin" "$work/HawkEdit.log" 2> /dev/null; then
            echo "  Qt could not start the '${HAWKEDIT_QPA:-offscreen}' platform; on macOS try" >&2
            echo "  HAWKEDIT_QPA=cocoa (HawkEdit may then open windows briefly)." >&2
        fi
        return 1
    fi

    # 3. one file per sweep, each with the fields the navigation code reads
    n="$(count_sweeps "$work/out")"
    if [[ $n -ne $n_in ]]; then
        echo "Error: HawkEdit wrote $n of $n_in sweep files, see $work/HawkEdit.log" >&2
        return 1
    fi
    for f in "$work"/out/cfrad.*.nc; do
        # header in a variable: grep -q in a pipe would stop ncdump early
        # (SIGPIPE), which pipefail counts as a failure
        header="$(ncdump -h "$f")"
        for v in VR SW NCP; do
            if ! grep -qE "^[[:space:]]+[a-z0-9_]+ ${v}\(" <<< "$header"; then
                missing+="    $(basename "$f"): $v"$'\n'
            fi
        done
    done
    if [[ -n "$missing" ]]; then
        echo "Error: VR, SW or NCP missing in the HawkEdit output:" >&2
        printf '%s' "$missing" | head -5 >&2
        return 1
    fi

    # 4. back to the 16-bit encoding, cfac in the *_correction variables
    sed "s#^georeference_corrections_path = .*#georeference_corrections_path = \"${cfac}\";#" \
        "$nav/params/RadxConvert_hawkedit_out.params" > "$work/out.params"
    rm -rf "$out.tmp"
    mkdir -p "$out.tmp"
    if ! RadxConvert -params "$work/out.params" -outdir "$out.tmp" \
            -f "$work"/out/cfrad.*.nc > "$work/RadxConvert_out.log" 2>&1; then
        echo "Error: RadxConvert failed, see $work/RadxConvert_out.log" >&2
        return 1
    fi
    n="$(count_sweeps "$out.tmp")"
    if [[ $n -ne $n_in ]]; then
        echo "Error: RadxConvert wrote $n of $n_in sweep files, see $work/RadxConvert_out.log" >&2
        return 1
    fi
    mkdir -p "$out.tmp/log"
    cp "$work/RadxConvert_in.log" "$work/RadxConvert_out.log" "$out.tmp/log/"
    tail -n 30 "$work/HawkEdit.log" > "$out.tmp/log/HawkEdit.log.tail"
    rm -rf "$out"
    mv "$out.tmp" "$out"
    rm -rf "$work"
    echo "$n_in sweep files"
}
