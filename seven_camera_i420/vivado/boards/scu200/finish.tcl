# Ordinary hierarchies keep the board view readable. No child BDs are imported.
proc group_checked {name cells} {
    set objects [get_bd_cells -quiet $cells]
    if {[llength $objects] < 2} {error "Missing hierarchy members for $name"}
    group_bd_cells $name $objects
}
group_checked Control_MicroBlaze_V {microblaze_riscv_0* mdm_1 axi_uartlite* axi_gpio* pmcbridge_0 axi_iic_0 axi_timer_0}
group_checked Clocks_and_Resets {clk_wiz_1 rst_clk_wiz_1_100M rst_video}
group_checked Sensor_Control {sensor_io sensor_resets mipi_bank_control camera_j31 camera_j26 camera_dvp}
group_checked IMX477_J31 {J31_*}
group_checked IMX219_J26 {J26_*}
group_checked OV5640_PMOD {OV5640_* ov5640_ingress_status}
group_checked LPDDR5_Store {axi_smc lpddrmc_0}
group_checked J17_and_DMA {J17_PCR1_DMA J17_Packet_Memory}
group_checked I420_Playout {frame_pool Planar_DMA Row_FIFO Local_I420_Preview preview_status}
group_checked USB4_PCIe {USB4_Refclk_Buffer PCIe_Control USB4_PCIe_Gen3_x4}
save_bd_design
validate_bd_design
verify_camera_atg
set dma I420_Playout/Planar_DMA
confirm_read_config [get_bd_cells $dma] $read_dma_config
confirm_read_config [get_bd_cells I420_Playout/Row_FIFO] $line_fifo_config
foreach {pin msb} {
    s_axis_mm2s_cmd_tdata 71 m_axis_mm2s_tdata 255 m_axis_mm2s_sts_tdata 7
    m_axi_mm2s_araddr 31 m_axi_mm2s_rdata 255
} {
    if {[get_property LEFT [get_bd_pins $dma/$pin]] != $msb} {error "Unexpected $pin width"}
}
if {[get_property CONFIG.c_include_s2mm [get_bd_cells $dma]] ne "Omit"} {error "Read-only mover expected"}
puts "DMA_VERIFIED 32-bit addressing, 256-bit data, 72-bit commands, 8-bit status"
save_bd_design
set design [get_files $name.bd]
if {[llength [glob -nocomplain [file join $out *.srcs sources_1 bd * *.bd]]] != 1} {
    error "Expected one editable source block design"
}
# Custom RTL must be instantiated in IPI, and every input must be wired.
set missing {}
foreach cell [get_bd_cells -hierarchical -filter {VLNV =~ "*:module_ref:*"}] {
    foreach pin [get_bd_pins -quiet -of_objects $cell -filter {DIR == I}] {
        if {![llength [get_bd_nets -quiet -of_objects $pin]]} {
            set intf [get_bd_intf_pins -quiet -of_objects $pin]
            if {![llength $intf] || ![llength [get_bd_intf_nets -quiet -of_objects $intf]]} {
                lappend missing $pin
            }
        }
    }
}
if {[llength $missing]} {error "Unconnected RTL inputs $missing"}
puts "ALL_RTL_INPUTS_WIRED"
# Generate out-of-context IP products. The IP catalog supplies its own
# implementation netlists for the video processors and memory controller.
set_property synth_checkpoint_mode Hierarchical $design
generate_target all $design
# Vivado can report success after a separate memory firmware build failed.
set phy [file join $out $name.gen sources_1 bd $name ip scu200_catalog_lpddrmc_0_0 ip_0]
foreach suffix {static_reg.vh dynamic_reg.vh ddrmc.elf ddrmc_pre_pat.elf} {
    set product [file join $phy scu200_catalog_lpddrmc_0_0_phy_$suffix]
    if {![file exists $product] || ![file size $product]} {
        error "Missing memory controller product $product. See $phy/MemGen.log"
    }
}
puts LPDDR5_PRODUCTS_OK
set wrapper [make_wrapper -files $design -top]
add_files -norecurse $wrapper
set_property top [format %s_wrapper $name] [get_filesets sources_1]
update_compile_order -fileset sources_1
puts "INTEGRATED_PROJECT_VALIDATED $name $wrapper"
close_project
