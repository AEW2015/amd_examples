#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
usage() {
    echo 'Usage: bash generate-projects.sh --check'
    echo '       bash generate-projects.sh CAPTURE_PART HOST_PART NEW_OUTPUT_DIRECTORY'
}
case ${1:-} in
    -h|--help) usage; exit 0 ;;
    --check)
        [[ $# == 1 ]] || { usage >&2; exit 2; }
        tclsh "$here/check.tcl"
        python3 -B "$here/packing.py"
        exit 0 ;;
esac
[[ $# == 3 && $1 =~ ^[[:alnum:]_.+-]+$ && $2 =~ ^[[:alnum:]_.+-]+$ && -n $3 ]] ||
    { usage >&2; exit 2; }
if [[ -n ${CAMERA_CONFIG:-} ]]; then
    CAMERA_CONFIG=$(realpath -e -- "$CAMERA_CONFIG")
    export CAMERA_CONFIG
fi
tool=$(command -v -- "${VIVADO:-vivado}") || { echo 'Set VIVADO or load the Vivado environment.' >&2; exit 1; }
tool=$(realpath -e -- "$tool")
tclsh "$here/check.tcl"
# Both projects and all logs are created outside the published source folder.
out=$(realpath -m -- "$3")
case "$out/" in
    "$(dirname "$here")/"*) echo 'Choose an output directory outside this example.' >&2; exit 2 ;;
esac
mkdir -- "$out"
cd -- "$out"
for role in capture host; do
    part=$1
    if [[ $role == host ]]; then part=$2; fi
    if ! "$tool" -mode batch -notrace -nojournal -log "$role.log" \
        -source "$here/build.tcl" -tclargs "$role" "$part" "$out/$role" \
        >"$role-console.log" 2>&1; then
        echo "Vivado stopped. Inspect $out/$role-console.log" >&2
        exit 1
    fi
    test -s "$role/$role.xpr"
    grep '^REOPEN_PASS ' "$role-console.log"
done
for name in quad_video packet_tx local_video planar_video pcie_stream; do
    grep -q "^REOPEN_PASS $name " capture-console.log host-console.log ||
        { echo "No validation marker for $name" >&2; exit 1; }
done
echo "Five independent diagrams validated in $out"
