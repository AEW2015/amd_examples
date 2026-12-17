#!/usr/bin/env bash
# Requires Icarus Verilog 12+ (iverilog and vvp) on PATH.
# Optional first argument is a Vivado-generated VPSS CSC hdl/verilog directory.
set -euo pipefail
if [[ $# -gt 0 ]]; then rtl=$(realpath "$1"); fi
cd -- "$(dirname -- "$0")"
project_rtl=../../rtl/isp/scu200_camera_isp.v
work=$(mktemp -d "${TMPDIR:-/tmp}/scu-isp-test.XXXXXX")
trap 'rm -f "$work/verify.vvp" "$work/color.vvp" "$work/csc.hex"; rmdir "$work"' EXIT
compile=(iverilog -g2012)
if [[ -n ${IVERILOG_BASE:-} ]]; then compile+=("-B$IVERILOG_BASE"); fi

for mode in 0 1; do
    "${compile[@]}" -s verify "-Pverify.RAW10=$mode" -o "$work/verify.vvp" "$project_rtl" verify.sv
    vvp "$work/verify.vvp"
done

if [[ $# -gt 0 ]]; then
    top=("$rtl"/*_v_csc.v)
    if [[ ${#top[@]} != 1 || ! -f ${top[0]} ]]; then
        echo "Expected one generated *_v_csc.v file under $rtl" >&2
        exit 1
    fi
    module=$(basename "${top[0]}" .v)
    if grep -Eq 'input[[:space:]]+\[71:0\][[:space:]]+s_axis_video_TDATA' "${top[0]}"; then
        bits=12
    elif grep -Eq 'input[[:space:]]+\[47:0\][[:space:]]+s_axis_video_TDATA' "${top[0]}"; then
        bits=8
    else
        echo 'Expected VPSS CSC with two pixels per clock and 8 or 12 bits per channel' >&2
        exit 1
    fi
    "${compile[@]}" -DSYNTHESIS -DCSC_MODULE="$module" "-Pcolor.BITS=$bits" \
        -I"$rtl" -s color -o "$work/color.vvp" "$project_rtl" color.sv "$rtl"/*.v
    tclsh > "$work/csc.hex" <<'EOF'
source ../../isp_program.tcl
foreach entry [camera_isp_commands] {
    lassign $entry op addr value mask
    if {$op eq "W" && $addr >= 65536} {
        puts [format "%08x%08x" $addr [expr {$value & 0xffffffff}]]
    }
}
EOF
    [[ $(wc -l < "$work/csc.hex") == 37 ]]
    vvp "$work/color.vvp" "+PROGRAM=$work/csc.hex"
fi
