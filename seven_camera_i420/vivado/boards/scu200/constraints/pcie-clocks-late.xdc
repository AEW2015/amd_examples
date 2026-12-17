# Keep the three qualified example clock groups under the diagram's hierarchy.
set pcie_reference [get_clocks sys_clk]
foreach {group pin_pattern} {
    pcie_ref_tx {*/USB4_PCIe_Gen3_x4/*gen_channel_container[0].*gen_gthe4_channel_inst[3].GTHE4_CHANNEL_PRIM_INST/TXOUTCLK}
    pcie_ref_user {*/USB4_PCIe_Gen3_x4/*phy_clk_i/bufg_gt_userclk/O}
    pcie_ref_internal {*/USB4_PCIe_Gen3_x4/*phy_clk_i/bufg_gt_intclk/O}
} {
    set pin [get_pins -quiet -hierarchical -filter [list NAME =~ $pin_pattern]]
    set clock [get_clocks -quiet -of_objects $pin]
    if {[llength $pcie_reference] != 1 || [llength $pin] != 1 || [llength $clock] != 1} {
        error "Missing PCIe reference clock group $group, pin $pin, clock $clock"
    }
    set_clock_groups -name $group -asynchronous -group $pcie_reference -group $clock
}
