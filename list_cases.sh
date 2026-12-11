#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# List the cases in cases/ and where each one stands
#
# Usage:
#   cd tdr_navcorr
#   ./list_cases.sh
#
# Columns:
#   case     name of the case (directory cases/<case>/)
#   window   START_TIME - END_TIME of its config (UTC)
#   rounds   rounds of 3_run_navcorr.sh saved in archive/
#   final    round adopted with 4_select_cfac.sh ("-" if none)
#   next     2_hawkedit_vr     VR is still to be rebuilt for the next round
#                              (./2_hawkedit_vr.sh, or ./run_navcorr.sh
#                              for all the rounds)
#            3_run_navcorr     VR rebuilt for the next round on both
#                              radars: ready for ./3_run_navcorr.sh
#            1_prepare_swp     no sweep files (step 1 not finished)
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"
warn_old_layout "$NAV_DIR"

names="$(list_case_names "$NAV_DIR")"
if [[ -z "$names" ]]; then
    print_cases "$NAV_DIR"
    exit 0
fi

config_value() {  # config_value <config.sh> <name>
    sed -nE "s/^$2=\"?([^\"]*)\"?.*/\1/p" "$1" 2> /dev/null | head -1 || true
}

printf '%-22s %-30s %6s %5s  %s\n' "case" "window (UTC)" "rounds" "final" "next"
while IFS= read -r name; do
    dir="$NAV_DIR/cases/$name"

    window="?"
    if [[ -f "$dir/archive/config.sh" ]]; then
        t0="$(config_value "$dir/archive/config.sh" START_TIME)"
        t1="$(config_value "$dir/archive/config.sh" END_TIME)"
        if [[ "${t0:0:10}" == "${t1:0:10}" ]]; then t1="${t1:11}"; fi
        window="$t0-$t1"
    fi

    rounds=0
    if [[ -d "$dir/archive" ]]; then rounds="$(last_round "$dir/archive")"; fi

    final="-"
    if [[ -f "$dir/archive/selected/selection.txt" ]]; then
        final="$(sed -nE 's/^Adopted: round ([0-9]+).*/\1/p' "$dir/archive/selected/selection.txt" | head -1)"
        final="${final:-?}"
    fi

    # same test as 3_run_navcorr.sh: edit/<radar>/APPLIED says the next
    # round, on both radars
    next=""
    for side in fore aft; do
        if ! ls "$dir/$side"/cfrad.*.nc > /dev/null 2>&1; then
            next="1_prepare_swp"; break
        fi
        if [[ "$(head -1 "$dir/edit/$side/APPLIED" 2> /dev/null || true)" != "round $((rounds + 1))" ]]; then
            next="2_hawkedit_vr"
        fi
    done
    if [[ -z "$next" ]]; then next="3_run_navcorr"; fi

    printf '%-22s %-30s %6s %5s  %s\n' "$name" "$window" "$rounds" "$final" "$next"
done <<< "$names"
