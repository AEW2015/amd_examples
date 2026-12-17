# This check uses only the currently open Vivado block design.
set cells [get_bd_cells -hierarchical]
if {[llength $cells] != 13} {error "Expected 13 catalog IP cells, got [llength $cells]"}
foreach c $cells {
    if {![string match "xilinx.com:ip:*" [get_property VLNV $c]]} {error "Noncatalog cell $c"}
}
if {[info exists wanted]} {
    dict for {cell params} $wanted {
        foreach {prop expected} $params {
            set actual [get_property $prop [get_bd_cells $cell]]
            if {$actual ne $expected} {error "$cell $prop expected $expected, got $actual"}
        }
    }
}
foreach {pin width} {
    J31_CSI2/mipi_phy_if_data_p 4 J31_CSI2/mipi_phy_if_data_n 4
    J31_CSI2/video_out_tdata 24 J31_CSI2/video_out_tuser 1 J31_CSI2/video_out_tdest 10
    Bayer_RGB/s_axis_video_tdata 24 Bayer_RGB/m_axis_video_tdata 72
    RGB_to_YUV420/m_axis_tdata 72 Write_I420/s_axis_video_tdata 72
    Write_I420/m_axi_mm_video_WDATA 128 Write_I420/m_axi_mm_video_AWADDR 32
    Host_JTAG/m_axi_rdata 32 Sensor_GPIO/gpio_io_o 2
} {
    set p [get_bd_pins $pin]
    if {[llength $p] != 1 || [get_property LEFT $p] != $width - 1} {error "Expected $width bits at $pin"}
}
foreach {field expected} {CLK_LANE_IO_LOC Y27 DATA_LANE0_IO_LOC U26 DATA_LANE1_IO_LOC Y29
    DATA_LANE2_IO_LOC W26 DATA_LANE3_IO_LOC W30 CMN_NUM_LANES 4 C_DPHY_LANES 4
    C_CSI_EN_ACTIVELANES false DPY_EN_REG_IF true C_HS_LINE_RATE 450 DPY_LINE_RATE 450
    CMN_PXL_FORMAT RAW12 CMN_NUM_PIXELS 2} {
    if {[get_property CONFIG.$field [get_bd_cells J31_CSI2]] ne $expected} {error "J31 $field mismatch"}
}
foreach {a b} {
    J31_CSI2/video_out RAW12_Video/S_AXIS
    RAW12_Video/M_AXIS Bayer_RGB/s_axis_video
    Bayer_RGB/m_axis_video RGB_to_YUV420/s_axis
    RGB_to_YUV420/m_axis Write_I420/s_axis_video
    Write_I420/m_axi_mm_video Frame_Bus/S01_AXI
    Frame_Bus/M00_AXI LPDDR5/S0_AXI
    Host_JTAG/M_AXI Controls/S00_AXI
    Controls/M06_AXI Frame_Bus/S00_AXI
} {
    set n [get_bd_intf_nets -of_objects [get_bd_intf_pins $a]]
    if {[llength $n] != 1 || $n ne [get_bd_intf_nets -of_objects [get_bd_intf_pins $b]]} {
        error "Missing interface $a to $b"
    }
}
if {[llength [get_bd_cells -hierarchical -quiet -filter {IS_LOCKED == 1}]]} {error "Locked IP"}
puts "IMX_VALID 13 catalog IP, no RTL references, J31 RAW12 4 x 450 Mb/s to planar writer, 128-bit memory bus"
