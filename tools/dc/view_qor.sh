#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 1 ]; then
    echo "Usage: $(basename "$0") <codec|spw>" >&2
    exit 1
fi

target="$1"
case "$target" in
    codec|spw) ;;
    *) echo "ERROR: unknown target '$target' (expected: codec or spw)" >&2; exit 1 ;;
esac

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tcl=""
for cand in \
    "$here/view_qor_data_${target}.tcl" \
    "$here/scripts_qor/view_qor_data_${target}.tcl"; do
    if [ -f "$cand" ]; then tcl="$cand"; break; fi
done

if [ -z "$tcl" ]; then
    tcl="$(find "$here" -maxdepth 2 -name "view_qor_data_*${target}*.tcl" -print -quit 2>/dev/null || true)"
fi

if [ -z "$tcl" ] || [ ! -f "$tcl" ]; then
    echo "ERROR: view_qor_data Tcl not found for '$target' (looked in $here and $here/scripts_qor/)" >&2
    exit 1
fi

echo "INFO: running dcnxt_shell -f $tcl"
dcnxt_shell -f "$tcl"
