# Program both independent image pipelines from one set of read-only tables.
source [file join [file dirname [info script]] isp_program.tcl]
set camera_init_cfg [camera_isp_generator_config [file join $out init]]

# Use one active-low release request from VIO. Release both pipelines
# together using a single synchronized reset pair in the video clock domain.
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 -set_param {
    CONFIG.C_EXT_RESET_HIGH 0
} sensor_resets
link_pins clk_wiz_1/clk_out1 sensor_resets/slowest_sync_clk
link_pins clk_wiz_1/locked sensor_resets/dcm_locked
link_pins mipi_bank_control/probe_out0 sensor_resets/ext_reset_in
link_pins sensor_resets/peripheral_reset mipi_bank_control/probe_in0

proc isp_channel {prefix port raw10 rate phy balls} {
    global camera_init_cfg
    set rx    ${prefix}_CSI2
    set crop  ${prefix}_RAW_Crop
    set demo  ${prefix}_Bayer
    set csc   ${prefix}_CSC
    set ctrl  ${prefix}_ISP_Init
    set pack  ${prefix}_YUYV
    set fifo  ${prefix}_word_cdc
    set format [expr {$raw10 ? "RAW10" : "RAW12"}]

    # Keep both receivers on the same bank clock and shared reset.
    set config [concat [list CONFIG.SupportLevel 1 CONFIG.CSI_CONTROLLER_REG_IF false \
        CONFIG.CMN_NUM_LANES 2 CONFIG.CMN_NUM_PIXELS 2 CONFIG.CMN_PXL_FORMAT $format \
        CONFIG.DPY_LINE_RATE $rate CONFIG.C_HS_LINE_RATE $rate CONFIG.HP_IO_BANK_SELECTION 45] $phy]
    set receiver [create_bd_cell -type ip -vlnv xilinx.com:ip:mipi_csi2_rx_subsystem:6.0 \
        -set_param $config $rx]
    foreach key {CLK_LANE_IO_LOC DATA_LANE0_IO_LOC DATA_LANE1_IO_LOC} expected $balls {
        if {[get_property CONFIG.$key $receiver] ne $expected} {
            error "$prefix $key must use package pin $expected"
        }
    }
    set mipi [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:mipi_phy_rtl:1.0 $port]
    connect_bd_intf_net $mipi [get_bd_intf_pins $rx/mipi_phy_if]

    set normalizer [create_bd_cell -type module -reference scu200_camera_isp $crop]
    set_property CONFIG.RAW10 $raw10 $normalizer
    create_bd_cell -type ip -vlnv xilinx.com:ip:v_demosaic:1.1 -set_param {
        CONFIG.SAMPLES_PER_CLOCK 2 CONFIG.MAX_DATA_WIDTH 12
        CONFIG.MAX_COLS 1920 CONFIG.MAX_ROWS 1080
    } $demo
    create_bd_cell -type ip -vlnv xilinx.com:ip:v_proc_ss:2.3 -set_param {
        CONFIG.C_TOPOLOGY 3 CONFIG.C_COLORSPACE_SUPPORT 1 CONFIG.C_CSC_ENABLE_WINDOW true
        CONFIG.C_SAMPLES_PER_CLK 2 CONFIG.C_MAX_DATA_WIDTH 12
        CONFIG.C_MAX_COLS 1920 CONFIG.C_MAX_ROWS 1080
    } $csc
    set generator [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_traffic_gen:3.0 $ctrl]
    set_property -dict $camera_init_cfg $generator
    create_bd_cell -type module -reference scu200_yuyv_pack $pack

    link_pins clk_wiz_1/clk_out2 $rx/dphy_clk_200M
    link_pins clk_wiz_1/clk_out1 $rx/video_aclk $crop/clk $ctrl/s_axi_aclk $demo/ap_clk $csc/aclk $pack/clk
    link_pins sensor_resets/peripheral_reset $crop/reset $pack/reset
    link_pins sensor_resets/peripheral_aresetn $rx/video_aresetn $ctrl/s_axi_aresetn $demo/ap_rst_n $csc/aresetn
    link_pins $crop/ctrl_core_en $rx/ctrl_core_en
    link_pins $crop/active_lanes $rx/active_lanes
    link_pins $crop/video_status sensor_io/status_[string tolower $prefix]

    link_pins $ctrl/done $crop/isp_done
    link_pins $ctrl/status $crop/isp_status
    bus $rx/video_out $crop/RAW
    bus $crop/BAYER $demo/s_axis_video
    bus $demo/m_axis_video $csc/s_axis
    bus $csc/m_axis $pack/YUV
    foreach ch {1 2} target [list $demo/s_axi_CTRL $csc/s_axi_ctrl] addr {0x00000000 0x00010000} {
        bus $ctrl/M_AXI_LITE_CH$ch $target
        assign_bd_address -offset $addr -range 64K -target_address_space [get_bd_addr_spaces $ctrl/Reg$ch] \
            [get_bd_addr_segs $target/Reg]
    }

    foreach name {valid sof eol} {
        link_pins $pack/word_$name $crop/word_$name $fifo/in_$name
    }
    link_pins $pack/word_data $fifo/in_data
    foreach name {fault metadata_valid frame_id} {
        link_pins $crop/word_$name $fifo/in_$name
    }
    link_pins $crop/word_capture_ticks $fifo/in_ticks
}

isp_channel J31 a 0 900 {
    CONFIG.CLK_LANE_IO_LOC_NAME IO_L1P_T0L_N0_DBC_45
    CONFIG.DATA_LANE0_IO_LOC_NAME IO_L2P_T0L_N2_45
    CONFIG.DATA_LANE1_IO_LOC_NAME IO_L3P_T0L_N4_45
} {Y27 U26 Y29}
isp_channel J26 b 1 912 {
    CONFIG.CLK_LANE_IO_LOC T29 CONFIG.DATA_LANE0_IO_LOC T31
    CONFIG.DATA_LANE1_IO_LOC R27
} {T29 T31 R27}
