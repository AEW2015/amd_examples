"""Verify source design count, instantiated cells and KU040 package pin coverage."""
import collections
import json
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1]
project = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "project"
[bd] = (project / "ku040_catalog.srcs/sources_1/bd").glob("*/*.bd")
design = json.loads(bd.read_text())["design"]
assert design["design_info"]["validated"] == "true"

def cells(node):
    for component in node["components"].values():
        if "components" in component:
            yield from cells(component)
        else:
            yield component["vlnv"].split(":")[1:3]

counts = collections.Counter(kind for kind, name in cells(design))
assert counts == {"ip": 27, "module_ref": 13}, counts
for letter in "ABCD":
    group = design["components"][f"PCam_{letter}"]
    assert collections.Counter(name for _, name in cells(group)) == {
        "blk_mem_gen": 2, "axi_traffic_gen": 1, "pcam_rx_axis": 1, "pcam_quad_tile": 1,
        "v_demosaic": 1, "v_proc_ss": 1, "vio": 1,
    }
    label = f"{letter}_ISP_Init"
    csi = f"{letter}_FMC_CSI2"
    init = group["components"][label]
    cfg = {k:v["value"] for k,v in init["parameters"].items()}
    assert cfg["C_ATG_MODE"] == "AXI4-Lite" and cfg["C_ATG_SYSINIT_MODES"] == "System_Test"
    assert cfg["C_ATG_SYSTEM_MAX_CHANNELS"] == "2" and cfg["C_ATG_MIF_DATA_DEPTH"] == "64"
    for channel, target in enumerate(("Bayer/s_axi_CTRL","CSC/s_axi_ctrl"), start=1):
        key = f"{label}_M_AXI_LITE_CH{channel}"
        low = (channel-1)*65536
        assert int(cfg[f"C_ATG_SYSTEM_CH{channel}_LOW"],16) == low
        assert int(cfg[f"C_ATG_SYSTEM_CH{channel}_HIGH"],16) == low + 65535
        assert set(group["interface_nets"][key]["interface_ports"]) == {
            f"{label}/M_AXI_LITE_CH{channel}", f"{letter}_{target}"}
    assert set(group["nets"][csi+"_pipeline_resetn"]["ports"]) == {
        csi+"/pipeline_resetn",label+"/s_axi_aresetn",letter+"_Bayer/ap_rst_n",letter+"_CSC/aresetn"}
    for pin in ("done","status"):
        assert set(group["nets"][label+"_"+pin]["ports"]) == {label+"/"+pin,csi+"/isp_"+pin}
    xci = (bd.parent / init["xci_path"]).resolve()
    gen = project / "ku040_catalog.gen/sources_1/bd/ku040_catalog/ip" / init["xci_name"]
    rom = {}
    for kind in ("addr", "ctrl", "data", "mask"):
        coe = xci.parent / cfg["C_ATG_SYSTEM_INIT_" + kind.upper() + "_MIF"]
        assert coe.resolve() == (project / "init" / f"isp_{kind}.coe").resolve()
        mem = gen / (init["xci_name"]+"_"+kind+".mem")
        rom[kind] = [int(word,16) for word in mem.read_text().split()]
        assert len(rom[kind]) == 64
        assert rom[kind] == [int(word,16) for word in coe.read_text().split("=")[-1].strip().rstrip(";").split(",")]
    assert rom["addr"][54:] == [0xffffffff]*10
    # Reconstruct the independent write map and readback checks.
    matrix = [748,2516,254,-412,-1387,1799,1799,-1634,-165,256,2048,2048,256,3840]
    csc = [0,1,1296,972,0,1295,0,971] + matrix*2
    writes = {0x10:1296,0x18:972,0x28:3}
    writes.update({0x10010+i*8:value & 0xffffffff for i,value in enumerate(csc)})
    writes.update({0x10000:0x81,0:0x81})
    rd = [0x10,0x18,0x28] + list(range(0x10010,0x10050,8)) + [0x10000,0]
    reads = {r:(writes[r],0xff if r in (0x10010,0x10018) else 0xffff) for r in rd}
    reads.update({0x10000:(0x80,0x80),0:(0x80,0x80)})
    pending = {}
    for i in range(54):
        ctrl, addr, data, mask = [rom[k][i] for k in ("ctrl","addr","data","mask")]
        assert (ctrl & ~0x10000) == (0x20000 | ((i+1)<<8) | 63)
        if ctrl & 0x10000:
            assert writes.pop(addr) == data and mask == 0xffffffff
            pending[addr] = data
        else:
            assert reads.pop(addr) == (data,mask) and (pending[addr] & mask) == data
    assert not writes and not reads
bits = set()
for name, meta in design["ports"].items():
    if "left" in meta:
        for bit in range(int(meta["right"]), int(meta["left"])+1):
            bits.add(f"{name}[{bit}]")
    else:
        bits.add(name)
pins = {}
for xdc in (root / "xdc").glob("*.xdc"):
    for line in xdc.read_text().splitlines():
        if "PACKAGE_PIN" in line:
            pin = re.search(r"PACKAGE_PIN\s+(\w+)", line)[1]
            port = line.split("get_ports ", 1)[1].rstrip()[:-1].strip("{}")
            assert pin not in pins and port not in pins.values(), (pin, port)
            pins[pin] = port
assert set(pins.values()) == bits and len(pins) == 55, (bits ^ set(pins.values()))
print(f"PASS {bd.name}, 4 PCam groups, 27 IP + 13 RTL instances, all four ISP programs, {len(bits)} unique package assignments")
