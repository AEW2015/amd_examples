#!/usr/bin/env bash
# Run from a Vivado/Vitis 2026.2 shell with Icarus Verilog 12 and tclsh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "${IMX477_ROOT:-$here/../..}" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/imx477-color.XXXXXXXX")
printf 'Scratch directory %s\n' "$work"
if [[ "${1:-}" == --rtl ]]; then
    rtl=$(realpath "${2:?Supply the generated CSC Verilog directory}")
    cd "$work"
else
    proj=$(realpath "${1:-$root/project}")
    ip="$proj/imx477_ip_only_4lane.gen/sources_1/bd/imx477_ip_only_4lane/ip/imx477_ip_only_4lane_RGB_to_YUV420_0"
    export CSC_SRC="$ip/bd_0/ip/ip_0/src"
    [[ -f "$CSC_SRC/v_csc_config.h" ]] || { echo "Generate project IP products first"; exit 1; }
    cd "$work"
    vitis-run --mode hls --tcl "$here/runhls.tcl" >hls.log 2>&1 || { tail -30 hls.log; exit 1; }
    rtl="$work/csc/sol/syn/verilog"
fi
top=("$rtl"/*_v_csc.v)
if [[ ${#top[@]} != 1 || ! -f ${top[0]} ]]; then
    echo "Expected one generated *_v_csc.v file in $rtl" >&2
    exit 1
fi
module=$(basename "${top[0]}" .v)
tclsh "$here/program.tcl" "$root/control/video.tcl" >program.hex
compile=(iverilog -g2012 -DSYNTHESIS -DCSC_MODULE="$module" -I"$rtl" -s check_color -o color.vvp)
if [[ -n ${IVERILOG_BASE:-} ]]; then compile+=("-B$IVERILOG_BASE"); fi
"${compile[@]}" "$here/csc.sv" "$rtl"/*.v
vvp color.vvp +PROGRAM=program.hex | tee color.log
grep -q '^CSC420_PASS' color.log
