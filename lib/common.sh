# Helpers shared by the tdr_navcorr scripts. Sourced, not run.

# Case directories
# ----------------
# Each case (one calibration leg, named by CASE in its config) has its own
# working directory cases/<CASE>/ with swp/ fore/ aft/ cfradial/
# corrections/ archive/ and DATA_cns_run. 1_prepare_swp.sh creates it; the other
# scripts take the case name as their first argument and write only in
# that case's directory, so several cases can be worked on side by side.
#
# cns_eldo_cai keeps the directory names read from DATA_cns_run in 60
# characters (directory*60 in cns_eldo_cai.f). An absolute path such as
# /Users/<user>/git/tdr_navcorr/cases/<CASE>/corrections is longer, so
# DATA_cns_run keeps them relative ('./corrections', './cfradial') and
# cns_eldo_cai runs in the case directory.

# case_name_ok <name>: a case name is one directory name made of
# letters, digits, '.', '_' and '-', starting with a letter or digit
case_name_ok() {
    [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# list_case_names <nav dir>: names of the case directories, one per line
list_case_names() {
    local d
    for d in "$1"/cases/*/; do
        if [[ ! -d "$d" ]]; then continue; fi
        d="${d%/}"
        echo "${d##*/}"
    done
}

# print_cases <nav dir>: the cases there are, for usage and error messages
print_cases() {
    local names
    names="$(list_case_names "$1")"
    if [[ -n "$names" ]]; then
        echo "Cases in $1/cases/:"
        echo "$names" | sed 's/^/  /'
    else
        echo "No case yet. Set one up with ./1_prepare_swp.sh configs/<case>.sh"
    fi
}

# resolve_case <nav dir> <case>: <case> is the name of a case, or the
# path of its directory (cases/<CASE>, with or without a trailing /).
# Sets CASE and CASE_DIR (absolute), or prints an error and returns 1.
resolve_case() {
    local nav="$1" arg="$2" name parent cases
    while [[ "$arg" == */ ]]; do arg="${arg%/}"; done
    name="${arg##*/}"
    if ! case_name_ok "$name"; then
        echo "Error: '$2' is not a case name." >&2
        return 1
    fi
    if [[ "$arg" == */* ]]; then
        # a path: it must lead to cases/ of this tdr_navcorr
        parent="$(cd "${arg%/*}" 2> /dev/null && pwd -P || true)"
        cases="$(cd "$nav/cases" 2> /dev/null && pwd -P || true)"
        if [[ -z "$parent" || "$parent" != "$cases" ]]; then
            echo "Error: $2 is not a case directory in $nav/cases/." >&2
            return 1
        fi
    fi
    if [[ ! -d "$nav/cases/$name" ]]; then
        echo "Error: no case '$name' (no directory cases/$name/)." >&2
        print_cases "$nav" >&2
        return 1
    fi
    CASE="$name"
    CASE_DIR="$nav/cases/$name"
}

# warn_old_layout <nav dir>: before cases/, the working directories were
# in the tdr_navcorr directory itself. If they are still there, say how
# to move them into a case directory.
warn_old_layout() {
    local nav="$1" d found="" name
    for d in swp fore aft archive cfradial corrections; do
        if [[ -d "$nav/$d" && -n "$(ls -A "$nav/$d")" ]]; then
            found="$found $d"
        fi
    done
    if [[ -f "$nav/DATA_cns_run" ]]; then found="$found DATA_cns_run"; fi
    if [[ -z "$found" ]]; then return 0; fi
    name="$(sed -nE 's/^CASE="?([^"]*)"?.*/\1/p' "$nav/archive/config.sh" 2> /dev/null | head -1 || true)"
    if ! case_name_ok "${name:-}"; then name="<case>"; fi
    cat >&2 <<EOF
Warning: $nav holds working directories of the old layout
  (${found# }), from before cases/<case>/.
  The scripts no longer use them. Move them into a case directory (mv
  keeps the file times that 3_run_navcorr.sh checks; cp does not):
    cd $nav
    mkdir -p cases/$name
    mv$found cases/$name/
EOF
}

# last_round <archive dir>: number of rounds saved there (0 if none)
last_round() {
    local n=0
    while [[ -f "$1/cfac.fore$((n + 1))" ]]; do n=$((n + 1)); done
    echo "$n"
}

# stale_sweeps <dir> <reference file>: the sweep files in <dir> that have
# not changed since <reference file> was written, one per line
stale_sweeps() {
    find "$1" -maxdepth 1 -name 'cfrad.*.nc' ! -newer "$2" | sort
}

# In-situ points per sweep
# ------------------------
# For each sweep, cns_eldo_cai keeps the gates it compares with the in-situ
# wind (echo within 5 km of the aircraft on rays within 5.7 deg of
# horizontal) in arrays of 500 per radar (vi_dhor, vi_vdop, vi_vinsitu in
# cns_eldo_cai.f). It does not check the count: past 500 it writes over
# other variables and the corrections are wrong, even with the in-situ
# weight at 0. Its log gives the count of each sweep on the line
#   -> dVINSITU_npts,swghts,mean,stdv :   <npts> ...
# (see docs/why_period_matters.md).

# insitu_overflow <cns_eldo_cai log> <limit>: prints
#   <sweeps> <sweeps over limit> <largest count> <its time HH:MM:SS> <its radar>
# (time and radar "-" when the log has no count)
insitu_overflow() {
    awk -v max="$2" '
        $1 == "HHMMSS" { t = $3 }
        $1 ~ /^RADAR\(aft=1,fore=2\)/ { r = ($NF == 1 ? "aft" : "fore") }
        /-> dVINSITU_npts/ {
            n++
            if ($4 + 0 > max) over++
            if (n == 1 || $4 + 0 > top) {
                top = $4 + 0
                tt = sprintf("%02d:%02d:%02d", int(t / 10000), int(t / 100) % 100, t % 100)
                rr = r
            }
        }
        END { printf "%d %d %d %s %s\n", n, over, top, (n ? tt : "-"), (n ? rr : "-") }
    ' "$1"
}

# Units of the cfac files
# -----------------------
# cns_eldo_cai writes pressure_alt_corr (and radar_alt_corr) in m; the
# DORADE correction block, read by soloiv, has them in km. Files in m are
# named *_total_m in archive/; the files for soloiv (fore/cfac.fore,
# aft/cfac.aft, archive/selected/cfac.*) are in km.

# to_soloiv_cfac <cfac in cns_eldo_cai units (m)> <output (km)>
to_soloiv_cfac() {
    awk -F'=' '
        { name = $1; gsub(/[ \t]/, "", name) }
        name == "pressure_alt_corr" || name == "radar_alt_corr" {
            printf "%s= %10.6f\n", $1, $2 / 1000.; next
        }
        { print }
    ' "$1" > "$2.tmp" && mv "$2.tmp" "$2"
}

# migrate_total_names <archive dir>
# Older runs named the sums archive/cfac.<radar>N_total (m). Rename them
# to archive/cfac.<radar>N_total_m.
migrate_total_names() {
    local f
    for f in "$1"/cfac.fore*_total "$1"/cfac.aft*_total; do
        if [[ -f "$f" && ! -e "${f}_m" ]]; then
            mv "$f" "${f}_m"
            echo "Renamed $f -> ${f}_m (altitude terms in m)"
        fi
    done
}

# resolve_path <path>: follow symbolic links (no readlink -f on older macOS)
resolve_path() {
    local p="$1" d
    while [[ -L "$p" ]]; do
        d="$(cd "$(dirname "$p")" && pwd)"
        p="$(readlink "$p")"
        [[ "$p" == /* ]] || p="$d/$p"
    done
    echo "$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")"
}

# git_desc <dir>: "commit (branch[, uncommitted changes]) top-level dir"
git_desc() {
    local top rev br dirty=""
    if ! top="$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)"; then
        echo "not a git checkout ($1)"
        return 0
    fi
    rev="$(git -C "$top" rev-parse --short HEAD 2> /dev/null || echo "no-commit")"
    br="$(git -C "$top" branch --show-current)"
    if [[ -z "$br" ]]; then br="detached"; fi
    if [[ -n "$(git -C "$top" status --porcelain --untracked-files=no)" ]]; then
        dirty=", uncommitted changes"
    fi
    echo "$rev ($br$dirty) $top"
}

# record_versions <nav dir> <label>: print the versions of the tools used.
# soloiv is usually an alias that a script cannot see: set SOLOIV_DIR to
# its checkout if it is not ~/git/soloiv.
record_versions() {
    local nav="$1" soloiv_dir arqc_dir radx
    soloiv_dir="${SOLOIV_DIR:-}"
    if [[ -z "$soloiv_dir" ]]; then
        if command -v soloiv > /dev/null 2>&1 && [[ -f "$(command -v soloiv)" ]]; then
            soloiv_dir="$(dirname "$(resolve_path "$(command -v soloiv)")")"
        else
            soloiv_dir="$HOME/git/soloiv"
        fi
    fi
    arqc_dir="$(dirname "$(resolve_path "$nav/cns_eldo_cai")")"
    radx="$(command -v RadxConvert || true)"
    if [[ -n "$radx" ]]; then radx="$(resolve_path "$radx")"; fi

    printf '%s  %s\n' "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '  %-18s %s\n' "tdr_navcorr" "$(git_desc "$nav")"
    printf '  %-18s %s\n' "soloiv" "$(git_desc "$soloiv_dir")"
    printf '  %-18s %s\n' "Airborne-Radar-QC" "$(git_desc "$arqc_dir")"
    printf '  %-18s %s\n' "RadxConvert" "${radx:-not found}"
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
