"""Check the two editable Vivado designs and write a CSV inventory of their actual cells."""
import csv
import json
import re
from collections import Counter
from pathlib import Path

root = Path(__file__).resolve().parent


def check(ok, what):
    if not ok:
        raise ValueError(what)


def leaves(design, prefix=""):
    for name, child in design["components"].items():
        path = prefix + name
        if "components" in child:
            yield from leaves(child, path + "/")
        else:
            check("vlnv" in child, f"Unexpected design reference at {path}")
            vendor, kind, core, version = child["vlnv"].split(":")
            yield path, kind, core, version


def connected(node, a, b, bus=True):
    key = "interface_" if bus else ""
    check(any({a, b} <= set(net[key + "ports"]) for net in node[key + "nets"].values()),
          f"Missing connection between {a} and {b}")


def read(board, num_ip, num_rtl):
    name = board + "_catalog"
    folder = root / board
    project = folder / "project"
    [bd] = (project / f"{name}.srcs/sources_1/bd").glob("*/*.bd")
    d = json.loads(bd.read_text())["design"]
    check(d["design_info"]["validated"] == "true", f"{board} not validated")
    xpr = (project / f"{name}.xpr").read_text()
    check(f'Name="TopModule" Val="{name}_wrapper"' in xpr, f"{board} wrapper")
    rtl = list((folder / "rtl").rglob("*.*v"))
    src = {}
    for f in rtl:
        check(f.name in xpr, f"{f} not included")
        for module in re.findall(r"^\s*module\s+(\w+)", f.read_text(), re.M):
            src[module] = f.relative_to(root)
    cells = list(leaves(d))
    kinds = Counter(kind for _, kind, _, _ in cells)
    check(kinds == Counter(ip=num_ip, module_ref=num_rtl, inline_hdl=int(board == "scu200")), kinds)
    check(len([c for _,_,c,_ in cells if c == "axi_traffic_gen"]) == (4 if board=="ku040" else 2), "ISP startup controllers")
    for path, kind, core, version in cells:
        check(not re.search(r"av1|aurora|xl(slice|concat|constant)|util_vector_logic", core, re.I), path)
        if kind == "module_ref":
            check(core in src, f"Missing RTL for {path}")
        inventory.append([board, path, kind, core, version, src.get(core, "")])
    print(f"{name} validated, {num_ip} catalog IP, {num_rtl} RTL instances, {len(rtl)} RTL files")
    return d


inventory = []
ku = read("ku040", 27, 13)
for cam in "ABCD":
    c = ku["components"]["PCam_" + cam]
    connected(c, f"{cam}_ISP_Init/M_AXI_LITE_CH1", f"{cam}_Bayer/s_axi_CTRL")
    connected(c, f"{cam}_ISP_Init/M_AXI_LITE_CH2", f"{cam}_CSC/s_axi_ctrl")
    connected(c, f"{cam}_FMC_CSI2/BAYER", f"{cam}_Bayer/s_axis_video")
    connected(c, f"{cam}_Bayer/m_axis_video", f"{cam}_CSC/s_axis")
    connected(c, f"{cam}_CSC/m_axis", f"{cam}_Tile_Controller/VIDEO")
connected(ku, "Mosaic_I420/I420", "PCR1/I420")
connected(ku, "PCR1/PACKET", "Packet_FIFO/S_AXIS")
connected(ku, "Packet_FIFO/M_AXIS", "Eth1_RGMII/PACKET")

def check_receiver(cam, rate, pixel_format):
    # The parent IP can display the requested rate even when the PHY uses its default.
    ip = root / "scu200/project/scu200_catalog.gen/sources_1/bd/scu200_catalog/ip"
    cores = {}
    for xci in (ip / f"scu200_catalog_{cam}_CSI2_0/bd_0/ip").glob("*/*.xci"):
        inst = json.loads(xci.read_text())["ip_inst"]
        core = inst["component_reference"].split(":")[2]
        cores[core] = inst["parameters"]["component_parameters"]
    for core in ("mipi_dphy", "mipi_csi2_rx_ctrl", "vfb"):
        actual = cores[core]["C_HS_LINE_RATE"][0]["value"]
        check(actual == str(rate), f"{cam} {core} has {actual} Mb/s, expected {rate}")
    check(cores["mipi_dphy"]["C_DPHY_LANES"][0]["value"] == "2", f"{cam} PHY lane count")
    ctrl = cores["mipi_csi2_rx_ctrl"]
    check(ctrl["CSI_LANES"][0]["value"] == "2", f"{cam} CSI lane count")
    check(ctrl["CMN_PXL_FORMAT"][0]["value"] == pixel_format, f"{cam} pixel format")
    print(f"PASS {cam} {pixel_format} 2 x {rate} Mb/s in generated PHY, CSI-2 and video bridge")


sc = read("scu200", 44, 18)
check_receiver("J31", 900, "RAW12")
check_receiver("J26", 912, "RAW10")
for n, (group, cam, field) in enumerate([
    ("IMX477_J31", "J31", "j31"), ("IMX219_J26", "J26", "j26"), ("OV5640_PMOD", "OV5640", "dvp")
]):
    c = sc["components"][group]
    if n < 2:
        connected(c, f"{cam}_ISP_Init/M_AXI_LITE_CH1", f"{cam}_Bayer/s_axi_CTRL")
        connected(c, f"{cam}_ISP_Init/M_AXI_LITE_CH2", f"{cam}_CSC/s_axi_ctrl")
        connected(c, f"{cam}_CSI2/video_out", f"{cam}_RAW_Crop/RAW")
        connected(c, f"{cam}_RAW_Crop/BAYER", f"{cam}_Bayer/s_axis_video")
        connected(c, f"{cam}_Bayer/m_axis_video", f"{cam}_CSC/s_axis")
        connected(c, f"{cam}_CSC/m_axis", f"{cam}_YUYV/YUV")
    else:
        connected(c, "OV5640_DVP/word_data", "OV5640_Scale/in_data", False)
        connected(c, "OV5640_Scale/out_data", "OV5640_word_cdc/in_data", False)
    connected(c, f"{cam}_word_cdc/M_WORD", f"{cam}_AXIS_FIFO/S_AXIS")
    connected(c, f"{cam}_AXIS_FIFO/M_AXIS", f"{cam}_word_cdc/S_WORD")
    writer = c["components"][cam + "_I420"]
    check(int(writer["parameters"]["CAMERA_BASE"]["value"], 0) == 0xB0000000 + n * 0x800000, cam)
    connected(sc, f"{group}/M_AXI", f"LPDDR5_Store/S0{n+2}_AXI")
    for signal in ("request", "allocation", "completion"):
        connected(sc, f"{group}/{signal}", f"I420_Playout/{field}_{signal}", False)
play = sc["components"]["I420_Playout"]
connected(play, "Local_I420_Preview/CMD", "Planar_DMA/S_AXIS_MM2S_CMD")
connected(play, "Planar_DMA/M_AXIS_MM2S_STS", "Local_I420_Preview/STS")
connected(play, "Planar_DMA/M_AXIS_MM2S", "Row_FIFO/S_AXIS")
connected(play, "Row_FIFO/M_AXIS", "Local_I420_Preview/LINE")
connected(play, "Planar_DMA/M_AXI_MM2S", "M_AXI_MM2S")
net = sc["components"]["J17_and_DMA"]
connected(net, "J17_PCR1_DMA/J17_WRITE", "J17_Packet_Memory/BRAM_PORTA")
connected(net, "J17_PCR1_DMA/J17_READ", "J17_Packet_Memory/BRAM_PORTB")
connected(sc, "I420_Playout/M_AXI_MM2S", "LPDDR5_Store/S05_AXI")
for name in ("data", "valid", "ready", "last", "frame_id", "camera", "frame_done", "abort", "transport_reset"):
    connected(sc, "I420_Playout/raw_" + name, "J17_and_DMA/raw_" + name, False)
connected(sc, "J17_and_DMA/raw_error", "I420_Playout/probe_in2", False)
connected(play, "probe_in2", "Local_I420_Preview/raw_error", False)
for channel, direction in [("CQ", "m"), ("CC", "s"), ("RQ", "s"), ("RC", "m")]:
    connected(sc, f"J17_and_DMA/{channel}", f"USB4_PCIe/{direction}_axis_{channel.lower()}")
for suffix in ("static_reg.vh", "dynamic_reg.vh", "ddrmc.elf", "ddrmc_pre_pat.elf"):
    [product] = (root / "scu200/project/scu200_catalog.gen").glob("sources_1/bd/*/ip/*lpddrmc*/ip_0/*_phy_" + suffix)
    check(product.stat().st_size, product)

with (root / "ip-inventory.csv").open("w", newline="") as output:
    table = csv.writer(output, lineterminator="\n")
    table.writerow(["Board", "Hierarchy", "Kind", "Module or IP", "Version", "RTL source"])
    table.writerows(sorted(inventory))
print("PASS 7 camera paths, 2 editable designs, 4 LPDDR5 products and the PCIe interfaces")
