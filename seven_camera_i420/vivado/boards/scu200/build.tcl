# One project, one user BD, a generated wrapper and the board pin constraints.
set here [file normalize [file dirname [info script]]]
if {[llength $argv] > 1} {error "Expected at most one new output directory"}
set out [file join $here project]
if {[llength $argv]} {set out [file normalize [lindex $argv 0]]}
set name scu200_catalog
if {[file exists $out]} {error "Select a new output directory. Already exists: $out"}
set_param general.maxThreads 2
create_project $name $out -part xcsu200p-sbva1024-2-e
set_property board_part xilinx.com:scu200_p:part0:1.1 [current_project]
set_property target_language Verilog [current_project]
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
foreach dir {rtl rtl/network rtl/isp} {
    add_files -norecurse [lsort [glob -directory [file join $here $dir] *.v *.sv]]
}
add_files -fileset constrs_1 -norecurse [glob -directory [file join $here constraints] *.xdc]
set_property PROCESSING_ORDER LATE [get_files pcie-clocks-late.xdc]
update_compile_order -fileset sources_1
create_bd_design $name

proc endpoint {name is_bus} {
    set kind [expr {[string first / $name] < 0 ? "ports" : "pins"}]
    set cmd [expr {$is_bus ? "get_bd_intf_$kind" : "get_bd_$kind"}]
    set obj [$cmd -quiet $name]
    if {[llength $obj] != 1} {error "Expected one $kind object for $name"}
    return $obj
}
proc bus {a b} {
    connect_bd_intf_net [endpoint $a 1] [endpoint $b 1]
}
proc link_pins {src args} {
    set driver [endpoint $src 0]
    set net [get_bd_nets -quiet -of_objects $driver]
    set sinks [lmap pin $args {endpoint $pin 0}]
    if {[llength $net]} {
        connect_bd_net -net $net {*}$sinks
    } else {
        connect_bd_net $driver {*}$sinks
    }
}
proc block {name ref} {return [create_bd_cell -type module -reference $ref $name]}

source [file join $here platform.tcl]
puts PLATFORM_CREATED
set ep USB4_PCIe_Gen3_x4
set clk100 clk_wiz_1/clk_out1
set clk200 clk_wiz_1/clk_out2
set store_clk $ep/user_clk
set store_reset rst_video/peripheral_reset
block sensor_io scu200_camera_sensor_io
block OV5640_DVP dvp_video_recovery
set_property -dict {CONFIG.FRAME_LINES 540 CONFIG.LINE_BYTES 1920} [get_bd_cells OV5640_DVP]
block OV5640_Scale scu200_dvp_scale_2x
block frame_pool camera_frame_pool
source [file join $here crossing.tcl]
source [file join $here reader_config.tcl]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_datamover -set_param $read_dma_config Planar_DMA
create_bd_cell -type ip -vlnv xilinx.com:ip:axis_data_fifo -set_param $line_fifo_config Row_FIFO
block Local_I420_Preview scu200_raw_preview_reader
block J17_PCR1_DMA scu200_native_network_transport
block USB4_Refclk_Buffer scu200_pcie_reference_buffer
block PCIe_Control pcie_link_control
foreach cam {J31 J26 OV5640} id {j31 j26 dvp} base {0x00000000B0000000 0x00000000B0800000 0x00000000B1000000} si {S02_AXI S03_AXI S04_AXI} {
    set cdc ${cam}_word_cdc
    set writer ${cam}_I420
    camera_crossing $cdc $clk100 $store_clk
    set_property CONFIG.CAMERA_BASE $base [block $writer camera_i420_writer]
    link_pins $clk100 $cdc/source_clk
    link_pins $store_clk $cdc/store_clk $writer/clk
    link_pins $store_reset $cdc/store_reset $writer/reset
    foreach signal {valid sof eol fault metadata_valid data frame_id ticks} {
        link_pins $cdc/out_$signal $writer/word_$signal
    }
    link_pins $writer/request frame_pool/${id}_request
    link_pins $writer/completion frame_pool/${id}_completion
    link_pins frame_pool/${id}_allocation $writer/allocation
    bus $writer/M_AXI axi_smc/$si
    link_pins camera_$id/probe_out0 sensor_io/ctl_$id
    link_pins sensor_io/probe_$id camera_$id/probe_in0
}
puts WRITERS_CREATED
link_pins $clk200 sensor_io/ref200 OV5640_DVP/ref200
link_pins $clk100 sensor_io/video_clk OV5640_DVP/clk OV5640_Scale/clk J17_PCR1_DMA/network_init_clk
foreach port {camera_power camera_aux camera_power2 camera_aux2 camera_sda camera_scl camera_sda2 camera_scl2 dvp_pwdn dvp_reset_n dvp_xclk dvp_sda dvp_scl} {
    link_pins sensor_io/$port $port
}
foreach port {dvp_data dvp_href dvp_vsync dvp_pclk} {link_pins $port OV5640_DVP/$port}
link_pins sensor_io/dvp_reset OV5640_DVP/reset OV5640_Scale/reset
link_pins sensor_io/dvp_uyvy OV5640_DVP/uyvy
link_pins OV5640_DVP/diagnostics ov5640_ingress_status/probe_in0
link_pins OV5640_DVP/input_loss sensor_io/dvp_input_loss
foreach pin {valid sof eol fault data frame_id ticks} {
    set field [expr {$pin eq "ticks" ? "capture_ticks" : $pin}]
    link_pins OV5640_DVP/word_$field OV5640_Scale/in_$pin
    link_pins OV5640_Scale/out_$pin OV5640_word_cdc/in_$pin
}
link_pins OV5640_Scale/out_valid OV5640_word_cdc/in_metadata_valid

source [file join $here isp.tcl]
puts ISP_CREATED
source [file join $here transport.tcl]
source [file join $here network-memory.tcl]
source [file join $here finish.tcl]
