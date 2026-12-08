#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Clear the working directories of the current period
# (swp/ fore/ aft/ archive/ corrections/ cfradial/), after asking.
#
# Usage:
#   cd tdr_navcorr
#   cp -R archive path/to/results/<case>    # save the results first
#   ./start_over.sh
#
# Works from any directory: it only deletes inside the directory that
# holds this script.
# ============================================================

NAV_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$NAV_DIR"

DIRS=(swp fore aft archive corrections cfradial)

echo "This deletes everything in these directories of $NAV_DIR:"
any=0
for d in "${DIRS[@]}"; do
    n=0
    if [[ -d "$d" ]]; then n="$(find "$d" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"; fi
    printf '  %-13s %s entries\n' "$d/" "$n"
    if [[ $n -gt 0 ]]; then any=1; fi
done
if [[ $any -eq 0 ]]; then
    echo "Nothing to delete."
    exit 0
fi

rounds=0
while [[ -f "archive/cfac.fore$((rounds + 1))" ]]; do rounds=$((rounds + 1)); done
if [[ $rounds -gt 0 ]]; then
    case_name="$(sed -nE 's/^CASE="?([^"]*)"?.*/\1/p' archive/config.sh 2> /dev/null | head -1)"
    echo ""
    echo "archive/ holds $rounds round(s) of case '${case_name:-unknown}'."
    if [[ ! -d archive/selected ]]; then
        echo "No final cfac has been selected (./4_select_cfac.sh)."
    fi
    echo "Save it first if you need it, e.g.:"
    echo "  cp -R archive path/to/results/${case_name:-<case>}"
fi

echo ""
read -r -p "Delete them? Type 'yes' to continue: " answer || answer=""
if [[ "$answer" != "yes" ]]; then
    echo "Nothing deleted."
    exit 1
fi

for d in "${DIRS[@]}"; do
    rm -rf "${NAV_DIR:?}/$d"
    mkdir -p "$NAV_DIR/$d"
done
echo "Cleared. Next: ./1_prepare_swp.sh configs/<case>.sh"
