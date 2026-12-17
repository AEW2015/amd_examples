#!/usr/bin/env bash
# Exercise the generated AMD IP in XSim with the generated ROM files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project=$(cd "${1:-$here/../../project}" && pwd)
gen="$project/scu200_catalog.gen/sources_1/bd/scu200_catalog"
ip="$gen/ip/scu200_catalog_J31_ISP_Init_0"
model=("$gen"/ipshared/*/hdl/axi_traffic_gen_v3_0_rfs.v)
if [[ ${#model[@]} != 1 || ! -f ${model[0]} || ! -d $ip ]]; then
    echo 'Run the Vivado project generator first' >&2
    exit 1
fi
# Both cameras share one setup. Compare all generated ROMs before testing J31.
for field in addr data ctrl mask; do
    cmp "$ip/scu200_catalog_J31_ISP_Init_0_${field}.mem" \
        "$gen/ip/scu200_catalog_J26_ISP_Init_0/scu200_catalog_J26_ISP_Init_0_${field}.mem"
done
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
cp "$ip"/scu200_catalog_J31_ISP_Init_0_*.mem .
vivado=${XILINX_VIVADO:-$(dirname "$(command -v xvlog)")/..}
xvlog "$vivado/data/verilog/src/glbl.v" "$here/../../rtl/isp/scu200_camera_isp.v"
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
