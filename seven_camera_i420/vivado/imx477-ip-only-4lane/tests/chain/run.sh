#!/usr/bin/env bash
# Run in a Vivado and Vitis 2026.2 shell with tclsh and GCC.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "${IMX477_ROOT:-$here/../..}" && pwd)
proj=$(realpath "${1:-$root/project}")
ip="$proj/imx477_ip_only_4lane.gen/sources_1/bd/imx477_ip_only_4lane/ip"
export BAYER_SRC="$ip/imx477_ip_only_4lane_Bayer_RGB_0/src"
export CSC_SRC="$ip/imx477_ip_only_4lane_RGB_to_YUV420_0/bd_0/ip/ip_0/src"
work=$(mktemp -d "${TMPDIR:-/tmp}/imx477-chain.XXXXXXXX")
printf 'Scratch directory %s\n' "$work"
cd "$work"
tclsh "$here/program.tcl" "$root/control/video.tcl" >program.hex
cmp program.hex "$here/csc.hex"
for core in bayer csc; do
    vitis-run --mode hls --tcl "$here/${core}_hls.tcl" >"$core.log" 2>&1 || { tail -30 "$core.log"; exit 1; }
done
vivado -mode batch -source "$root/tests/writer_native.tcl" >write.log 2>&1 || { tail -30 write.log; exit 1; }
grep -q '^PLANAR_WRITER_PASS' write.log
bash "$here/chain.sh" "$work/bayer/sol/syn/verilog" "$work/csc/sol/syn/verilog" "$work/writer-sim/writer_sim.gen/sources_1/ip/imx477_writer"
