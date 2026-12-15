# Source-only descriptions shared by the Vivado builder and the offline checks.
set projects {capture {quad_video packet_tx} host {local_video planar_video pcie_stream}}

# Read data, never source another project's setup script.
proc camera_settings {text} {
    set result {}
    foreach {key value} $text {
        if {[dict exists $result $key]} {error "Duplicate option $key"}
        if {$key eq "pcie_quad"} {
            if {![regexp {^[A-Za-z0-9_]+$} $value]} {error "Invalid PCIe quad"}
        } elseif {$key in {sensor0 sensor1}} {
            if {[llength $value] != 4 || ![string is integer -strict [lindex $value 0]]} {
                error "$key requires bank, clock, data0 and data1"
            }
            foreach pin [lrange $value 1 end] {
                if {![regexp {^[A-Z]+[0-9]+$} $pin]} {error "Invalid package ball for $key"}
                if {[info exists occupied($pin)]} {error "Repeated package ball"}
                set occupied($pin) 1
            }
        } else {error "Unknown configuration option $key"}
        dict set result $key $value
    }
    return $result
}

proc load_settings {} {
    if {![info exists ::env(CAMERA_CONFIG)]} {return {}}
    set f [open $::env(CAMERA_CONFIG) r]
    set data [read $f]
    close $f
    return [camera_settings $data]
}

proc bayer_path {name bits cols rows cfg} {
    global video_pins reset_pins
    set b ${name}_bayer
    set c ${name}_color
    core $b v_demosaic:1.1 [list SAMPLES_PER_CLOCK 2 MAX_DATA_WIDTH $bits MAX_COLS $cols MAX_ROWS $rows]
    core $c v_proc_ss:2.3 [list C_TOPOLOGY 3 C_SAMPLES_PER_CLK 2 C_MAX_DATA_WIDTH $bits C_MAX_COLS $cols C_MAX_ROWS $rows]
    if {[dict exists $cfg $name]} {
        lassign [dict get $cfg $name] bank ck d0 d1
        set rx ${name}_rx
        set rate [expr {$bits == 12 ? 900 : 912}]
        core $rx mipi_csi2_rx_subsystem:6.0 [list SupportLevel 1 CSI_CONTROLLER_REG_IF false \
            CMN_NUM_LANES 2 CMN_NUM_PIXELS 2 CMN_PXL_FORMAT RAW$bits C_HS_LINE_RATE $rate \
            HP_IO_BANK_SELECTION $bank CLK_LANE_IO_LOC $ck DATA_LANE0_IO_LOC $d0 DATA_LANE1_IO_LOC $d1]
        boundary $rx/mipi_phy_if ${name}_MIPI
        fixed $rx/ctrl_core_en 1 1
        fixed $rx/active_lanes 2 1
        lappend ::ref_pins $rx/dphy_clk_200M
        lappend video_pins $rx/video_aclk
        lappend reset_pins $rx/video_aresetn
        interface_link $rx/video_out $b/s_axis_video
    } else {
        stream $b/s_axis_video ${name}_RAW 3 100000000
    }
    interface_link $b/m_axis_video $c/s_axis
    stream $c/m_axis ${name}_VIDEO 0 100000000
    control $b/s_axi_CTRL ${name}_BAYER_CTRL
    control $c/s_axi_ctrl ${name}_COLOR_CTRL
    lappend video_pins $b/ap_clk $c/aclk $c/aclk_axis $c/aclk_ctrl
    lappend reset_pins $b/ap_rst_n $c/aresetn_ctrl
    if {[input_exists $c/aresetn]} {lappend reset_pins $c/aresetn}
}

proc draw {diagram cfg} {
    global video_pins reset_pins ref_pins
    set video_pins {}
    set reset_pins {}
    set ref_pins {}
    switch -- $diagram {
        quad_video {
            foreach name {camA camB camC camD} {bayer_path $name 10 1296 972 {}}
        }
        local_video {
            bayer_path sensor0 12 1920 1080 $cfg
            bayer_path sensor1 10 1920 1080 $cfg
            # Third source is already synchronous AXI video. Its sensor adapter is external.
            core parallel_fifo axis_data_fifo:2.0 {FIFO_DEPTH 1024 FIFO_MEMORY_TYPE block
                TDATA_NUM_BYTES 4 HAS_TLAST 1 TUSER_WIDTH 1}
            stream parallel_fifo/S_AXIS YUYV_IN 4 100000000
            stream parallel_fifo/M_AXIS YUYV_OUT 0 100000000
            lappend video_pins parallel_fifo/s_axis_aclk
            lappend reset_pins parallel_fifo/s_axis_aresetn
        }
        packet_tx {
            core packets axis_data_fifo:2.0 {FIFO_DEPTH 1024 FIFO_MEMORY_TYPE block
                TDATA_NUM_BYTES 8 IS_ACLK_ASYNC 1 FIFO_MODE 2 HAS_TKEEP 1
                HAS_PROG_FULL 1 PROG_FULL_THRESH 768 HAS_WR_DATA_COUNT 1 HAS_RD_DATA_COUNT 1}
            core bytes_out axis_dwidth_converter:1.1 {S_TDATA_NUM_BYTES 8 M_TDATA_NUM_BYTES 1
                HAS_TKEEP 1 HAS_TLAST 1}
            stream packets/S_AXIS PACKET_IN 8 100000000
            interface_link packets/M_AXIS bytes_out/S_AXIS
            stream bytes_out/M_AXIS MAC_BYTES 0 125000000
            foreach pin {prog_full axis_rd_data_count axis_wr_data_count} {signal_port packets/$pin $pin}
            domain source_clk 100000000 packets/s_axis_aclk source_resetn packets/s_axis_aresetn PACKET_IN
            domain tx_clk 125000000 {packets/m_axis_aclk bytes_out/aclk} tx_resetn bytes_out/aresetn MAC_BYTES
        }
        planar_video {
            core pattern v_tpg:8.2 {HAS_AXI4S_SLAVE 1 SAMPLES_PER_CLOCK 2
                MAX_DATA_WIDTH 8 MAX_COLS 1920 MAX_ROWS 1080}
            core convert v_proc_ss:2.3 {C_TOPOLOGY 3 C_COLORSPACE_SUPPORT 0 C_SAMPLES_PER_CLK 2
                C_MAX_DATA_WIDTH 8 C_MAX_COLS 1920 C_MAX_ROWS 1080}
            core writer v_frmbuf_wr:3.1 {SAMPLES_PER_CLOCK 2 MAX_DATA_WIDTH 8 MAX_COLS 1920
                MAX_ROWS 1080 HAS_Y_U_V8_420 1}
            stream pattern/s_axis_video VIDEO_IN 6 100000000
            interface_link pattern/m_axis_video convert/s_axis
            interface_link convert/m_axis writer/s_axis_video
            control pattern/s_axi_CTRL PATTERN_CTRL
            control convert/s_axi_ctrl COLOR_CTRL
            control writer/s_axi_CTRL WRITER_CTRL
            memory_port writer/m_axi_mm_video FRAME_WRITE 0xB0000000 32M
            set video_pins {pattern/ap_clk convert/aclk convert/aclk_axis convert/aclk_ctrl writer/ap_clk}
            set reset_pins {pattern/ap_rst_n convert/aresetn_ctrl writer/ap_rst_n}
            if {[input_exists convert/aresetn]} {lappend reset_pins convert/aresetn}
        }
        pcie_stream {
            set settings {pl_link_cap_max_link_speed 8.0_GT/s pl_link_cap_max_link_width X4
                xdma_axi_intf_mm AXI_Stream xdma_rnum_chnl 1 xdma_wnum_chnl 1}
            if {[dict exists $cfg pcie_quad]} {
                lappend settings en_gt_selection true select_quad [dict get $cfg pcie_quad]
            }
            core dma xdma:4.2 $settings
            boundary dma/pcie_mgt pcie_link
            boundary dma/pcie_cfg_mgmt pcie_config
            domain sys_clk 100000000 dma/sys_clk perst_n dma/sys_rst_n {}
            domain gt_clk 100000000 dma/sys_clk_gt {} {} {}
            signal_port dma/user_lnk_up link_up
            dma_streams dma
        }
        default {error "Unknown diagram $diagram"}
    }
    if {[llength $ref_pins]} {domain ref200 200000000 $ref_pins {} {} {}}
    if {[llength $video_pins]} {domain video_clk 100000000 $video_pins video_resetn $reset_pins auto}
}
