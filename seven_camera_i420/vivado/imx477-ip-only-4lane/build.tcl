# Recreate the complete IMX477 snapshot project in Vivado 2026.2.
# No user HDL, module references, imported BDs, or external IP repositories.
set here [file dirname [file normalize [info script]]]
if {[llength $argv] > 2 || ([llength $argv] == 2 && [lindex $argv 1] ne "check")} {
    error "Expected an optional new output directory followed by optional check"
}
set out [file join $here project]
if {[llength $argv]} {set out [file normalize [lindex $argv 0]]}
if {[file exists $out]} {error "Select a new output directory. Already exists: $out"}
set name imx477_ip_only_4lane
set_param general.maxThreads 2
create_project $name $out -part xcsu200p-sbva1024-2-e
set_property board_part xilinx.com:scu200_p:part0:1.1 [current_project]
set_property target_language Verilog [current_project]
add_files -fileset constrs_1 -norecurse [file join $here j31.xdc]
create_bd_design $name

# Record the requested parameters and verify them again after propagation.
set wanted {}
proc core {name spec {parameters {}}} {
    global wanted
    set cell [create_bd_cell -type ip -vlnv xilinx.com:ip:$spec $name]
    if {[llength $parameters]} {set_property -dict $parameters $cell}
    dict set wanted $name $parameters
    return $cell
}
proc bus {left right} {
    set args {}
    foreach pin [list $left $right] {
        if {[string first / $pin] < 0} {set obj [get_bd_intf_ports $pin]} else {set obj [get_bd_intf_pins $pin]}
        if {[llength $obj] != 1} {error "Missing interface $pin"}
        lappend args $obj
    }
    connect_bd_intf_net {*}$args
}
proc wire {args} {
    set pins {}
    foreach p $args {
        if {[string first / $p] < 0} {set obj [get_bd_ports $p]} else {set obj [get_bd_pins $p]}
        if {[llength $obj] != 1} {error "Missing signal $p"}
        lappend pins $obj
    }
    connect_bd_net {*}$pins
}

# J31 connector, board-specific clocks, reset, IIC and memory.
foreach {port hz} {sys_diff_clock 200000000 default_sysclk1_lpddrmc 266670000} {
    create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 $port
    set_property CONFIG.FREQ_HZ $hz [get_bd_intf_ports $port]
}
create_bd_intf_port -mode Master -vlnv xilinx.com:interface:lpddr5_rtl:1.0 lpddr5_sdram_4g
create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:mipi_phy_rtl:1.0 J31
create_bd_intf_port -mode Master -vlnv xilinx.com:interface:iic_rtl:1.0 sensor_iic
create_bd_port -dir O -from 1 -to 0 sensor_pins
create_bd_port -dir I -type rst resetn
set_property CONFIG.POLARITY ACTIVE_LOW [get_bd_ports resetn]

# MIPI D-PHY, CSI-2 protocol, RAW12 stream, Bayer interpolation, CSC, I420 storage.
core J31_CSI2 mipi_csi2_rx_subsystem:6.0 {
    CONFIG.SupportLevel 1 CONFIG.CSI_CONTROLLER_REG_IF true
    CONFIG.CMN_NUM_LANES 4 CONFIG.CMN_NUM_PIXELS 2 CONFIG.CMN_PXL_FORMAT RAW12
    CONFIG.C_CSI_EN_ACTIVELANES false CONFIG.DPY_EN_REG_IF true
    CONFIG.DPY_LINE_RATE 450 CONFIG.C_HS_LINE_RATE 450 CONFIG.HP_IO_BANK_SELECTION 45
    CONFIG.CLK_LANE_IO_LOC_NAME IO_L1P_T0L_N0_DBC_45
    CONFIG.DATA_LANE0_IO_LOC_NAME IO_L2P_T0L_N2_45
    CONFIG.DATA_LANE1_IO_LOC_NAME IO_L3P_T0L_N4_45
    CONFIG.DATA_LANE2_IO_LOC_NAME IO_L4P_T0U_N6_DBC_45
    CONFIG.DATA_LANE3_IO_LOC_NAME IO_L5P_T0U_N8_45
}
core RAW12_Video axis_subset_converter:1.1 {
    CONFIG.S_TDATA_NUM_BYTES 3 CONFIG.M_TDATA_NUM_BYTES 3
    CONFIG.S_TUSER_WIDTH 1 CONFIG.M_TUSER_WIDTH 1 CONFIG.S_HAS_TLAST 1 CONFIG.M_HAS_TLAST 1
    CONFIG.S_TDEST_WIDTH 10 CONFIG.M_TDEST_WIDTH 1 CONFIG.M_TID_WIDTH 1
    CONFIG.M_HAS_TKEEP 1 CONFIG.M_HAS_TSTRB 1
    CONFIG.TDATA_REMAP {tdata[23:0]} CONFIG.TUSER_REMAP {tuser[0:0]} CONFIG.TLAST_REMAP {tlast[0:0]}
    CONFIG.TDEST_REMAP 1'b0 CONFIG.TID_REMAP 1'b0 CONFIG.TKEEP_REMAP 3'b111 CONFIG.TSTRB_REMAP 3'b111
}
core Bayer_RGB v_demosaic:1.1 {
    CONFIG.SAMPLES_PER_CLOCK 2 CONFIG.MAX_DATA_WIDTH 12
    CONFIG.MAX_COLS 2048 CONFIG.MAX_ROWS 1080
}
core RGB_to_YUV420 v_proc_ss:2.3 {
    CONFIG.C_TOPOLOGY 3 CONFIG.C_COLORSPACE_SUPPORT 0 CONFIG.C_CSC_ENABLE_WINDOW true
    CONFIG.C_SAMPLES_PER_CLK 2 CONFIG.C_MAX_DATA_WIDTH 12
    CONFIG.C_MAX_COLS 2048 CONFIG.C_MAX_ROWS 1080
}
core Write_I420 v_frmbuf_wr:3.1 {
    CONFIG.SAMPLES_PER_CLOCK 2 CONFIG.MAX_DATA_WIDTH 12 CONFIG.MAX_COLS 2048
    CONFIG.MAX_ROWS 1080 CONFIG.HAS_Y_U_V8_420 1 CONFIG.HAS_RGB8 0
}
bus J31 J31_CSI2/mipi_phy_if
bus J31_CSI2/video_out RAW12_Video/S_AXIS
bus RAW12_Video/M_AXIS Bayer_RGB/s_axis_video
bus Bayer_RGB/m_axis_video RGB_to_YUV420/s_axis
bus RGB_to_YUV420/m_axis Write_I420/s_axis_video

# The host uses a single JTAG master for the control registers and for reading a still.
core Host_JTAG jtag_axi:1.2 {CONFIG.PROTOCOL 0}
core Controls smartconnect:1.0 {CONFIG.NUM_SI 1 CONFIG.NUM_MI 7}
core Sensor_IIC axi_iic:2.1
core Sensor_GPIO axi_gpio:2.0 {
    CONFIG.C_GPIO_WIDTH 2 CONFIG.C_ALL_OUTPUTS 1 CONFIG.C_IS_DUAL 1
    CONFIG.C_ALL_INPUTS_2 1 CONFIG.C_GPIO2_WIDTH 1 CONFIG.C_DOUT_DEFAULT 0x00000000
}
core Frame_Bus smartconnect:1.0 {CONFIG.NUM_SI 2 CONFIG.NUM_MI 2}
core LPDDR5 lpddrmc:1.0 {
    CONFIG.LPDDR5_BOARD_INTERFACE lpddr5_sdram_4g
    CONFIG.LPDDR_ADDRESS_BLOCK_BASEADDR 0x00080000000
    CONFIG.SYSCLK_BOARD_INTERFACE default_sysclk1_lpddrmc
    CONFIG.USER_XSDB_INTF_EN TRUE
}
bus sensor_iic Sensor_IIC/IIC
wire Sensor_GPIO/gpio_io_o sensor_pins
wire LPDDR5/cal_done Sensor_GPIO/gpio2_io_i
bus Host_JTAG/M_AXI Controls/S00_AXI
bus Controls/M06_AXI Frame_Bus/S00_AXI
bus Write_I420/m_axi_mm_video Frame_Bus/S01_AXI
bus Frame_Bus/M00_AXI LPDDR5/S0_AXI
bus Frame_Bus/M01_AXI LPDDR5/S1_AXI
bus default_sysclk1_lpddrmc LPDDR5/SYS_CLK
bus lpddr5_sdram_4g LPDDR5/LPDDR5
foreach {slot interface base} {
    M00_AXI Sensor_GPIO/S_AXI 0x40000000
    M01_AXI Sensor_IIC/S_AXI 0x40800000
    M02_AXI J31_CSI2/csirxss_s_axi 0x41000000
    M03_AXI Bayer_RGB/s_axi_CTRL 0x42000000
    M04_AXI RGB_to_YUV420/s_axi_ctrl 0x43000000
    M05_AXI Write_I420/s_axi_CTRL 0x44000000
} {
    bus Controls/$slot $interface
    assign_bd_address -offset $base -range 64K -target_address_space [get_bd_addr_spaces Host_JTAG/Data] [get_bd_addr_segs $interface/Reg]
}
foreach space {Host_JTAG/Data Write_I420/Data_m_axi_mm_video} {
    assign_bd_address -offset 0x80000000 -range 1G -target_address_space [get_bd_addr_spaces $space] [get_bd_addr_segs LPDDR5/LPDDRMC_S0_AXI/LPDDRMC_ADDRESS_BLOCK]
    if {$space eq "Host_JTAG/Data"} {
        assign_bd_address -offset 0xC0000000 -range 1G -with_name SEG_DDR_S1 -target_address_space [get_bd_addr_spaces $space] [get_bd_addr_segs LPDDR5/LPDDRMC_S1_AXI/LPDDRMC_ADDRESS_BLOCK]
    } else {
        exclude_bd_addr_seg -target_address_space [get_bd_addr_spaces $space] [get_bd_addr_segs LPDDR5/LPDDRMC_S1_AXI/LPDDRMC_ADDRESS_BLOCK]
    }
}
core Sensor_Clocks clk_wiz:6.0 {
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 200 CONFIG.CLKOUT2_USED true
    CONFIG.CLK_IN1_BOARD_INTERFACE Custom CONFIG.PRIM_IN_FREQ 200.000
    CONFIG.PRIM_SOURCE Differential_clock_capable_pin
    CONFIG.RESET_BOARD_INTERFACE resetn CONFIG.USE_BOARD_FLOW false
}
core System_Reset proc_sys_reset:5.0 {
    CONFIG.RESET_BOARD_INTERFACE resetn CONFIG.USE_BOARD_FLOW true
}
bus sys_diff_clock Sensor_Clocks/CLK_IN1_D
wire resetn Sensor_Clocks/resetn System_Reset/ext_reset_in
wire Sensor_Clocks/locked System_Reset/dcm_locked
wire Sensor_Clocks/clk_out2 J31_CSI2/dphy_clk_200M
wire Sensor_Clocks/clk_out1 System_Reset/slowest_sync_clk J31_CSI2/lite_aclk J31_CSI2/video_aclk \
    RAW12_Video/aclk Bayer_RGB/ap_clk RGB_to_YUV420/aclk Write_I420/ap_clk Host_JTAG/aclk \
    Controls/aclk Frame_Bus/aclk Sensor_IIC/s_axi_aclk Sensor_GPIO/s_axi_aclk \
    LPDDR5/aclk0 LPDDR5/aclk1 LPDDR5/dbg_apb_clk
wire System_Reset/interconnect_aresetn LPDDR5/apb_rst_n
wire System_Reset/peripheral_aresetn J31_CSI2/lite_aresetn J31_CSI2/video_aresetn \
    RAW12_Video/aresetn Bayer_RGB/ap_rst_n RGB_to_YUV420/aresetn Write_I420/ap_rst_n \
    Host_JTAG/aresetn Controls/aresetn Frame_Bus/aresetn Sensor_IIC/s_axi_aresetn Sensor_GPIO/s_axi_aresetn
save_bd_design
validate_bd_design
save_bd_design
source [file join $here verify.tcl]
if {[lindex $argv 1] eq "check"} {close_project; exit}
set design [get_files $name.bd]
set_property synth_checkpoint_mode Hierarchical $design
generate_target all $design
set ipdir [file join $out $name.gen sources_1 bd $name ip]
set phy [file join $ipdir ${name}_LPDDR5_0 ip_0]
foreach suffix {static_reg.vh dynamic_reg.vh ddrmc.elf ddrmc_pre_pat.elf} {
    set file [file join $phy ${name}_LPDDR5_0_phy_$suffix]
    if {![file exists $file] || ![file size $file]} {error "Missing $file. Check $phy/MemGen.log"}
}
puts "IMX_LPDDR5_PRODUCTS_OK"
set wrapper [make_wrapper -files $design -top]
add_files -norecurse $wrapper
set_property top ${name}_wrapper [get_filesets sources_1]
update_compile_order -fileset sources_1
puts "IMX_READY $name $wrapper"
close_project
