#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
rtl=$(cd "$here/../rtl" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
compile=(iverilog -g2012)
simulate=(vvp)
if [[ -n ${ICARUS_LIB:-} ]]; then
    compile+=(-B "$ICARUS_LIB")
    simulate+=(-M "$ICARUS_LIB")
fi
run_test() {
    local tb=$1
    shift
    "${compile[@]}" -s "$tb" -o "$tb" "$here/$tb.sv" "$@"
    "${simulate[@]}" "$tb"
}
run_test ethernet_tb "$rtl/ethernet_record_tx.sv"
python3 "$here/verify_ethernet.py"
run_test tile_tb "$rtl/pcam_quad_tile.sv"
run_test mosaic_tb "$rtl/mosaic_i420.sv" "$rtl/pcr1_records.sv"
python3 "$here/verify_mosaic.py"
