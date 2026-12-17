#!/usr/bin/env bash
# Run in a fresh scratch directory. Supply generated Bayer, CSC and writer IP folders.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bayer=$(realpath "$1")
csc=$(realpath "$2")
writer=$(realpath "$3")
wr="$writer/hdl/verilog"
for d in "$bayer" "$csc" "$wr"; do
    for f in "$d"/*.dat; do if [[ -f $f ]]; then cp "$f" .; fi; done
    xvlog -i "$d" "$d"/*.v
done
xvlog "$writer"/sim/imx477_writer.v
xvlog -sv "$here/chain.sv"
cp "$here/csc.hex" .
xelab -mt 2 planar_writer_tb -s chain
xsim chain -runall | tee chain.log
grep -q '^CHAIN_PASS' chain.log
