# vivado -mode batch -source build.tcl -tclargs NEW_PROJECT_DIRECTORY
# The project uses local sources. Keep isp_program.tcl, rtl/ and xdc/ together with this script.
set root [file dirname [file normalize [info script]]]
if {[llength $argv] > 1} {error "Expected at most one new output directory"}
set out [file join $root project]
if {[llength $argv]} {set out [file normalize [lindex $argv 0]]}
if {[file exists $out]} {error "Choose a new directory. Existing project left unchanged: $out"}
set name ku040_catalog
set_param general.maxThreads 2
create_project $name $out -part xcku040-fbva676-1-c
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
add_files -norecurse [lsort [glob [file join $root rtl *.sv] [file join $root rtl *.v]]]
add_files -fileset constrs_1 -norecurse [lsort [glob [file join $root xdc *.xdc]]]
set_property PROCESSING_ORDER LATE [get_files pcam_cdc.xdc]
update_compile_order -fileset sources_1
create_bd_design $name
source [file join $root isp_program.tcl]
set init_cfg [isp_generator_config [file join $out init]]

proc ip {label type options} {
    set definition [lindex [get_ipdefs -filter "NAME == $type"] end]
    if {$definition eq ""} {error "Missing catalog IP $type"}
    set obj [create_bd_cell -type ip -vlnv $definition $label]
    if {$type eq "blk_mem_gen"} {set_property CONFIG.use_bram_block Stand_Alone $obj}
    set_property -dict $options $obj
    return $obj
}
proc rtl {label module} {create_bd_cell -type module -reference $module $label}
proc net {args} {
    set pins [get_bd_pins $args]
    if {[llength $pins] != [llength $args]} {error "Missing or ambiguous pins: $args"}
    connect_bd_net $pins
}
proc bus {a b} {connect_bd_intf_net [get_bd_intf_pins $a] [get_bd_intf_pins $b]}
proc port {pin name} {
    set p [get_bd_pins $pin]
    set args [list -dir [get_property DIR $p]]
    if {[get_property LEFT $p] ne ""} {lappend args -from [get_property LEFT $p] -to [get_property RIGHT $p]}
    connect_bd_net [create_bd_port {*}$args $name] $p
}
proc setup {ctrl index target base} {
    bus $ctrl/M_AXI_LITE_CH$index $target
    assign_bd_address -offset $base -range 64K -target_address_space [get_bd_addr_spaces $ctrl/Reg$index] [get_bd_addr_segs $target/Reg]
}

# Board-level clock, sensor power and open-drain FMC control. Global reset is
# generated from Clock Wizard lock and the sensor VIO manual reset bit.
ip Clock_125MHz clk_wiz {CONFIG.PRIM_IN_FREQ 250 CONFIG.PRIM_SOURCE Differential_clock_capable_pin
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 125 CONFIG.USE_RESET false}
foreach side {p n} {port Clock_125MHz/clk_in1_$side clk_$side}
ip FMC_VIO vio {CONFIG.C_NUM_PROBE_IN 1 CONFIG.C_PROBE_IN0_WIDTH 2 CONFIG.C_NUM_PROBE_OUT 1
    CONFIG.C_PROBE_OUT0_WIDTH 4 CONFIG.C_PROBE_OUT0_INIT_VAL 0x0}
rtl FMC_I2C pcam_control
net Clock_125MHz/locked FMC_I2C/locked
net FMC_VIO/probe_out0 FMC_I2C/controls
net FMC_I2C/sense FMC_VIO/probe_in0
foreach pin {scl sda cam_pwup} {port FMC_I2C/$pin $pin}
set clocks {Clock_125MHz/clk_out1 FMC_I2C/clk FMC_VIO/clk}
set resets {FMC_I2C/reset}
set power {FMC_I2C/cam_pwup}

# Four independently tuned and resettable receive chains, in the SAME BD.
rtl Mosaic_I420 mosaic_i420
foreach letter {A B C D} {
    set r ${letter}_FMC_CSI2
    set taps ${letter}_Tap_VIO
    set b ${letter}_Bayer
    set c ${letter}_CSC
    set init ${letter}_ISP_Init
    set t ${letter}_Tile_Controller
    set y ${letter}_Y_BRAM
    set u ${letter}_UV_BRAM
    rtl $r pcam_rx_axis
    foreach pin {cam_clk_p cam_clk_n cam_data_p cam_data_n cam_lp0_p cam_lp0_n cam_lpclk_p cam_lpclk_n} {
        port $r/$pin ${letter}_$pin
    }
    ip $taps vio {CONFIG.C_NUM_PROBE_IN 1 CONFIG.C_PROBE_IN0_WIDTH 256 CONFIG.C_NUM_PROBE_OUT 1
        CONFIG.C_PROBE_OUT0_WIDTH 20 CONFIG.C_PROBE_OUT0_INIT_VAL 0x12c96}
    net $r/monitor $taps/probe_in0
    net $taps/probe_out0 $r/tap_control
    ip $b v_demosaic {CONFIG.SAMPLES_PER_CLOCK 2 CONFIG.MAX_DATA_WIDTH 12 CONFIG.MAX_COLS 1296 CONFIG.MAX_ROWS 972}
    ip $c v_proc_ss {CONFIG.C_TOPOLOGY 3 CONFIG.C_SAMPLES_PER_CLK 2 CONFIG.C_MAX_DATA_WIDTH 12 CONFIG.C_MAX_COLS 1296 CONFIG.C_MAX_ROWS 972}
    ip $init axi_traffic_gen $init_cfg
    setup $init 1 $b/s_axi_CTRL 0x00000000
    setup $init 2 $c/s_axi_ctrl 0x00010000
    net $init/done $r/isp_done
    net $init/status $r/isp_status
    net $r/pipeline_resetn $b/ap_rst_n $c/aresetn $init/s_axi_aresetn
    rtl $t pcam_quad_tile
    bus $r/BAYER $b/s_axis_video
    bus $b/m_axis_video $c/s_axis
    bus $c/m_axis $t/VIDEO
    foreach pin {frame_open verdict_ready verdict_valid verdict_good recover published} {net $r/$pin $t/$pin}

    # Two slots in each simple dual-port memory. Port B is a one-cycle read.
    foreach {mem depth} [list $y 76800 $u 38400] {
        ip $mem blk_mem_gen [list CONFIG.Interface_Type Native CONFIG.Memory_Type Simple_Dual_Port_RAM \
            CONFIG.Assume_Synchronous_Clk true CONFIG.Use_Byte_Write_Enable false \
            CONFIG.Write_Width_A 16 CONFIG.Write_Depth_A $depth CONFIG.Read_Width_B 16 \
            CONFIG.Enable_A Use_ENA_Pin CONFIG.Enable_B Use_ENB_Pin \
            CONFIG.Register_PortB_Output_of_Memory_Primitives false \
            CONFIG.Register_PortB_Output_of_Memory_Core false CONFIG.Use_RSTB_Pin false]
        lappend clocks $mem/clka $mem/clkb
    }
    net $t/store_pair $y/ena $y/wea
    net $t/store_chroma $u/ena $u/wea
    net $t/write_address $y/addra
    net $t/read_address $y/addrb
    net $t/chroma_write_address $u/addra
    net $t/chroma_read_address $u/addrb
    net $t/y_data $y/dina
    net $t/uv_data $u/dina
    net $y/doutb $t/y_pair
    net $u/doutb $t/chroma_pair
    net Mosaic_I420/read_$letter $y/enb $u/enb
    foreach pin {snapshot leased read_index chroma_read_index} {lappend shared($pin) $t/$pin}
    foreach pin {available pixels} {net Mosaic_I420/${pin}_$letter $t/$pin}
    lappend clocks $r/clk $taps/clk $b/ap_clk $c/aclk $init/s_axi_aclk $t/clk
    lappend resets $r/reset $t/reset
    lappend power $r/cam_pwup
}
foreach pin {snapshot leased read_index chroma_read_index} {net Mosaic_I420/$pin {*}$shared($pin)}

# Complete packets must be buffered before Ethernet transmission begins.
rtl PCR1 pcr1_records
ip Packet_FIFO axis_data_fifo {CONFIG.FIFO_MODE 2 CONFIG.FIFO_DEPTH 8192 CONFIG.TDATA_NUM_BYTES 1 CONFIG.HAS_TLAST 1}
rtl Eth1_RGMII ethernet_record_tx
rtl Eth1_MDIO ku040_gigabit_phy
bus Mosaic_I420/I420 PCR1/I420
bus PCR1/PACKET Packet_FIFO/S_AXIS
bus Packet_FIFO/M_AXIS Eth1_RGMII/PACKET
lappend clocks Mosaic_I420/clk PCR1/clk Packet_FIFO/s_axis_aclk Eth1_RGMII/clk Eth1_MDIO/clk
lappend resets Mosaic_I420/reset PCR1/reset Eth1_RGMII/reset Eth1_MDIO/reset
net {*}$clocks
net {*}$resets
net {*}$power
net FMC_I2C/resetn Packet_FIFO/s_axis_aresetn
foreach pin {eth_txd eth_txc eth_ctl eth_reset_n sfp_tx_disable} {port Eth1_RGMII/$pin $pin}
foreach pin {mdc mdio} {port Eth1_MDIO/$pin eth_$pin}

# These are expandable hierarchy cells, never independent child designs.
foreach letter {A B C D} {
    group_bd_cells PCam_$letter [get_bd_cells ${letter}_*]
    foreach {old new} {clka clk_125 enb read_enable} {
        set pin [get_bd_pins -quiet PCam_$letter/$old]
        if {[llength $pin]} {set_property NAME $new $pin}
    }
}
validate_bd_design
foreach letter {A B C D} {
    set label ${letter}_ISP_Init
    set obj [get_bd_cells PCam_$letter/$label]
    set ip_dir [file join $out $name.srcs sources_1 bd $name ip ${name}_${label}_0]
    foreach {key expected} $init_cfg {
        set actual [get_property $key $obj]
        if {[string match "*_MIF" $key]} {
            set actual [file normalize [file join $ip_dir $actual]]
            if {![file exists $actual]} {error "$obj missing ROM $actual"}
        }
        if {$actual ne $expected} {error "$obj $key expected $expected, got $actual"}
    }
    puts "KU040_ISP_READY $obj AXI4-Lite two channels with [llength [isp_commands]] operations"
}
foreach cell [get_bd_cells -hierarchical -filter {TYPE != hier}] {
    foreach pin [get_bd_pins -quiet -of_objects $cell -filter {DIR == I}] {
        if {![llength [get_bd_nets -quiet -of_objects $pin]] && ![llength [get_bd_intf_pins -quiet -of_objects $pin]]} {
            error "Unconnected input $pin"
        }
    }
}
save_bd_design
set design [get_files $name.bd]
# VPSS generates internal IP products in .gen. Count editable source designs only.
if {[llength [glob -nocomplain [file join $out *.srcs sources_1 bd * *.bd]]] != 1} {error "Expected exactly one block design"}
set_property synth_checkpoint_mode Hierarchical $design
generate_target all $design
set wrapper [make_wrapper -files $design -top]
add_files -norecurse $wrapper
set_property top ${name}_wrapper [current_fileset]
update_compile_order -fileset sources_1
puts "KU040_CATALOG_READY [get_property DIRECTORY [current_project]] wrapper=$wrapper"
close_project
