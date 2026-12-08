# Helpers shared by the tdr_navcorr scripts. Sourced, not run.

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
