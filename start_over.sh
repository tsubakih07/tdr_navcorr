#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Delete one case directory, cases/<case>/ (its sweep files and all its
# rounds), after asking. Other cases are not touched.
#
# Usage:
#   cd tdr_navcorr
#   cp -R cases/<case>/archive path/to/results/<case>   # if you need it elsewhere
#   ./start_over.sh <case>
#   ./1_prepare_swp.sh configs/<case>.sh                # to set it up again
#
# Works from any directory: it only deletes inside cases/ of the
# directory that holds this script.
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$NAV_DIR/lib/common.sh"

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <case>"
    print_cases "$NAV_DIR"
    exit 1
fi
resolve_case "$NAV_DIR" "$1" || exit 1
warn_old_layout "$NAV_DIR"
cd "$NAV_DIR"   # not inside the directory to delete

echo "This deletes the case directory cases/$CASE/ of $NAV_DIR:"
for d in swp fore aft archive corrections cfradial; do
    n=0
    if [[ -d "$CASE_DIR/$d" ]]; then
        n="$(find "$CASE_DIR/$d" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"
    fi
    printf '  %-13s %s entries\n' "$d/" "$n"
done

rounds=0
if [[ -d "$CASE_DIR/archive" ]]; then rounds="$(last_round "$CASE_DIR/archive")"; fi
if [[ $rounds -gt 0 ]]; then
    echo ""
    echo "cases/$CASE/archive/ holds $rounds round(s)."
    if [[ ! -d "$CASE_DIR/archive/selected" ]]; then
        echo "No final cfac has been selected (./4_select_cfac.sh $CASE)."
    fi
    echo "Save it first if you need it, e.g.:"
    echo "  cp -R cases/$CASE/archive path/to/results/$CASE"
fi

echo ""
read -r -p "Delete cases/$CASE/? Type 'yes' to continue: " answer || answer=""
if [[ "$answer" != "yes" ]]; then
    echo "Nothing deleted."
    exit 1
fi

rm -rf "${CASE_DIR:?}"
echo "Deleted cases/$CASE/."
if [[ -f "$NAV_DIR/configs/$CASE.sh" ]]; then
    echo "To set it up again: ./1_prepare_swp.sh configs/$CASE.sh"
else
    echo "To set it up again: ./1_prepare_swp.sh configs/<config of $CASE>.sh"
fi
