#!/usr/bin/env bash
# Vivado 2026.2 and XSim on PATH. Use --sim-only with a previously generated
# scratch project if XSim needs to run in a separate compiler environment.
set -euo pipefail
test_dir=$(cd -- "$(dirname -- "$0")" && pwd)
sim_only=0
if [[ ${1:-} == --sim-only ]]; then
    sim_only=1
    shift
fi
project=$(realpath -m "${1:?Pass a new scratch project path}")
if [[ "$sim_only" == 0 ]]; then
    vivado -mode batch -notrace -nojournal -nolog -source "$test_dir/run.tcl" -tclargs "$project"
fi
ip=$project/crossing_test.gen/sources_1/bd/crossing_dut
tool=${XILINX_VIVADO:-${VIVADO_ROOT:-}}
if [[ -z "$tool" ]]; then
    tool=$(dirname "$(dirname "$(realpath "$(command -v xvlog)")")")
fi
cd "$(mktemp -d "$project/xsim.XXXXXX")"
xvlog --sv "$test_dir/../../rtl/camera_word_cdc.sv" \
    "$ip/ip/crossing_dut_J31_word_cdc_0/sim/crossing_dut_J31_word_cdc_0.sv" \
    "$test_dir/crossing_tb.sv"
xvlog "$ip/ip/crossing_dut_J31_AXIS_FIFO_0/sim/crossing_dut_J31_AXIS_FIFO_0.v" \
    "$ip/sim/rtl/crossing_dut.v" "$tool/data/verilog/src/glbl.v"
xelab --mt 2 --debug typical --relax -L axis_infrastructure_v1_1_1 -L axis_data_fifo_v2_0_18 \
    -L unisims_ver -L unimacro_ver -L secureip -L xpm --snapshot crossing_tb_behav crossing_tb glbl
xsim crossing_tb_behav --runall | tee results.log
grep -q '^CROSSING_PASS ' results.log
