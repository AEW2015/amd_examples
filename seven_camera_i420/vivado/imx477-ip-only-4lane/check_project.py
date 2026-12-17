"""Verify the saved Vivado design and generate a flat catalog inventory."""
import csv
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(__file__).resolve().parent
prj = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "project"
name = "imx477_ip_only_4lane"
[bd] = (prj / f"{name}.srcs/sources_1/bd").glob("*/*.bd")
design = json.loads(bd.read_text())["design"]
cells = design["components"]
assert bd.stem == name and design["design_info"]["validated"] == "true"
assert len(cells) == 13
assert all(b["vlnv"].startswith("xilinx.com:ip:") for b in cells.values())
xpr = ET.parse(prj / f"{name}.xpr")
files = [e.get("Path") for e in xpr.findall(".//File") if e.get("Path")]
sources = [p for p in files if re.search(r"\.(?:v|sv|vhd|vhdl)$", p)]
assert len(sources) == 1 and sources[0].endswith("/imx477_ip_only_4lane_wrapper.v") and "$PGENDIR" in sources[0]
assert xpr.find(f".//Option[@Name='TopModule'][@Val='{name}_wrapper']") is not None
assert any(p.endswith("j31.xdc") for p in files)
gen = prj / f"{name}.gen/sources_1/bd" / name
wrapper = (gen / "hdl" / f"{name}_wrapper.v").read_text()
pins = re.findall(r"PACKAGE_PIN (\w+) \[get_ports \{?(\w+)", (root / "j31.xdc").read_text())
assert len(pins) == len(set(p for p, _ in pins)) == 16
assert all(re.search(r"\b" + signal + r"\b", wrapper) for _, signal in pins)
assert wrapper.count("IOBUF ") == 2
ip = gen / "ip"
csc = (ip / f"{name}_RGB_to_YUV420_0/bd_0/ip/ip_0/src/v_csc_config.h").read_text()
for key, value in dict(ENABLE_420=1, MAX_DATA_WIDTH=12, SAMPLES_PER_CLOCK=2, MAX_COLS=2048).items():
    assert re.search(rf"^#define\s+{key}\s+{value}\s*$", csc, re.M), key
for suffix in ("ddrmc.elf", "ddrmc_pre_pat.elf", "static_reg.vh", "dynamic_reg.vh"):
    assert (ip / f"{name}_LPDDR5_0/ip_0/{name}_LPDDR5_0_phy_{suffix}").stat().st_size
for block, prop, val in [
    ("Write_I420", "HAS_Y_U_V8_420", "1"), ("J31_CSI2", "CMN_NUM_LANES", "4"),
    ("J31_CSI2", "CMN_PXL_FORMAT", "RAW12"), ("J31_CSI2", "C_HS_LINE_RATE", "450"),
    ("J31_CSI2", "DPY_LINE_RATE", "450"), ("J31_CSI2", "DPY_EN_REG_IF", "true"),
    ("J31_CSI2", "C_CSI_EN_ACTIVELANES", "false"),
    ("Bayer_RGB", "MAX_DATA_WIDTH", "12"), ("RGB_to_YUV420", "C_COLORSPACE_SUPPORT", "0")
]:
    assert cells[block]["parameters"][prop]["value"] == val, (block, prop)
# Check delivered subcores independently of the GUI-facing properties.
rx = ip / f"{name}_J31_CSI2_0/bd_0"
cores = {}
for xci in rx.glob("ip/*/*.xci"):
    block = json.loads(xci.read_text())["ip_inst"]
    key = block["component_reference"].split(":")[2]
    cores[key] = {k: v[0]["value"] for k, v in block["parameters"]["component_parameters"].items()}
for key in ("mipi_dphy", "mipi_csi2_rx_ctrl", "vfb"):
    assert cores[key]["C_HS_LINE_RATE"] == "450", key
phy = cores["mipi_dphy"]
assert phy["C_DPHY_LANES"] == "4" and phy["C_EN_REG_IF"] == "true"
assert cores["mipi_csi2_rx_ctrl"]["CSI_LANES"] == "4"
assert cores["mipi_csi2_rx_ctrl"]["CMN_PXL_FORMAT"] == "RAW12"
assert phy["CLK_LANE_IO_LOC"] == "Y27"
xdc = (root / "j31.xdc").read_text()
for polarity in "pn":
    assert re.search(rf"input\s+\[3:0\]\s*J31_data_{polarity};", wrapper)
for i, (p, n) in enumerate([("U26", "T26"), ("Y29", "Y30"), ("W26", "V26"), ("W30", "V30")]):
    assert phy[f"DATA_LANE{i}_IO_LOC"] == p
    for ball, pol in ((p, "p"), (n, "n")):
        assert f"PACKAGE_PIN {ball} [get_ports {{J31_data_{pol}[{i}]}}]" in xdc
[inner] = rx.glob("*.bd")
segments = json.loads(inner.read_text())["design"]["addressing"]["/"]["address_spaces"]["csirxss_s_axi"]["segments"]
assert int(segments["rx"]["offset"], 0) == 0 and int(segments["phy"]["offset"], 0) == 4096
print("PASS generated D-PHY, CSI-2 and video bridge at 450 Mb/s per lane, four RX pairs, D-PHY registers at +0x1000")

def addresses(master):
    [space] = design["addressing"]["/" + master]["address_spaces"].values()
    return {r["address_block"].split("/")[1]: int(r["offset"], 0)
            for r in space["segments"].values() if "is_excluded" not in r and r["offset"] != "0xC0000000"}
assert addresses("Write_I420") == {"LPDDR5": 0x80000000}
assert addresses("Host_JTAG") == dict(LPDDR5=0x80000000, Sensor_IIC=0x40800000, Sensor_GPIO=0x40000000,
                                      J31_CSI2=0x41000000, Bayer_RGB=0x42000000,
                                      RGB_to_YUV420=0x43000000, Write_I420=0x44000000)
with (root / "ip-inventory.csv").open("w", newline="") as out:
    table = csv.writer(out, lineterminator="\n")
    table.writerow(["Instance", "Catalog name", "IP version", "JTAG base"])
    for key, row in cells.items():
        base = addresses("Host_JTAG").get(key)
        table.writerow([key, *row["vlnv"].split(":")[2:], f"0x{base:08X}" if base else ""])
print("PASS 13 catalog IP, 0 custom HDL, generated top, 16 pin assignments, CSC 420, memory products and address map")
