#!/usr/bin/env bash
# Exercise the generated AMD IP in XSim with the generated ROM files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project=$(cd "${1:-$here/../project}" && pwd)
gen="$project/ku040_catalog.gen/sources_1/bd/ku040_catalog"
ip="$gen/ip/ku040_catalog_A_ISP_Init_0"
model=("$gen"/ipshared/*/hdl/axi_traffic_gen_v3_0_rfs.v)
if [[ ${#model[@]} != 1 || ! -f ${model[0]} || ! -d $ip ]]; then
    echo 'Run the Vivado project generator first' >&2
    exit 1
fi
if [[ $# == 3 ]]; then
    bayer=$(realpath "$2")
    csc=$(realpath "$3")
elif [[ $# -gt 1 ]]; then
    echo "Supply PROJECT_DIR followed by both generated HLS register files" >&2
    exit 1
fi
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
cp "$ip"/ku040_catalog_A_ISP_Init_0_*.mem .
vivado=${XILINX_VIVADO:-$(dirname "$(command -v xvlog)")/..}
xvlog "$vivado/data/verilog/src/glbl.v"
xvlog -i "$(dirname "${model[0]}")/src/verilog" "${model[0]}" "$ip"/sim/*.v
if [[ $# == 3 ]]; then
    xvlog "$bayer" "$csc"
    xvlog -sv -d REAL_CTRL -d "BAYER_CONTROL=$(basename "$bayer" .v)" \
        -d "CSC_CONTROL=$(basename "$csc" .v)" "$here/isp_init_tb.sv"
else
    xvlog -sv "$here/isp_init_tb.sv"
fi
xelab -L xpm -L unisims_ver -L secureip -mt 2 glbl isp_init_tb -s isp_init_sim
xsim isp_init_sim -runall | tee transcript.log
grep -q 'PASS real ATG' transcript.log
