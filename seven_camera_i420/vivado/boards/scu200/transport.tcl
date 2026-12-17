# LPDDR5 is accessed by the three independent writers, the packed frame
# reader and the processor. SmartConnect performs arbitration and CDC.
bus Planar_DMA/M_AXI_MM2S axi_smc/S05_AXI
bus Local_I420_Preview/CMD Planar_DMA/S_AXIS_MM2S_CMD
bus Planar_DMA/M_AXIS_MM2S_STS Local_I420_Preview/STS
bus Planar_DMA/M_AXIS_MM2S Row_FIFO/S_AXIS
bus Row_FIFO/M_AXIS Local_I420_Preview/LINE
link_pins $store_clk Planar_DMA/m_axi_mm2s_aclk Planar_DMA/m_axis_mm2s_cmdsts_aclk Row_FIFO/s_axis_aclk
link_pins rst_video/peripheral_aresetn Planar_DMA/m_axi_mm2s_aresetn Planar_DMA/m_axis_mm2s_cmdsts_aresetn Row_FIFO/s_axis_aresetn
foreach client {J31_I420/M_AXI J26_I420/M_AXI OV5640_I420/M_AXI Planar_DMA/Data_MM2S} {
    set space [get_bd_addr_spaces $client]
    assign_bd_address -offset 0x80000000 -range 1G -target_address_space $space \
        [get_bd_addr_segs lpddrmc_0/LPDDRMC_S0_AXI/LPDDRMC_ADDRESS_BLOCK]
    exclude_bd_addr_seg -target_address_space $space \
        [get_bd_addr_segs lpddrmc_0/LPDDRMC_S1_AXI/LPDDRMC_ADDRESS_BLOCK]
}
foreach cell {frame_pool Local_I420_Preview} {
    link_pins $store_clk $cell/clk
    link_pins $store_reset $cell/reset
}
link_pins $store_clk PCIe_Control/pcie_clk J17_PCR1_DMA/pcie_clk
link_pins lpddrmc_0/cal_done Local_I420_Preview/cal_done_async
foreach field {valid camera slot token frame_id} {
    link_pins frame_pool/job_$field Local_I420_Preview/job_$field
}
link_pins Local_I420_Preview/job_ready frame_pool/job_ready
foreach {field sink} {valid done camera camera slot slot token token} {
    link_pins Local_I420_Preview/release_$field frame_pool/raw_$sink
}
# J17 and the local preview share a PCR1 packet stream to the hard PCIe core.
foreach p {valid last abort data frame_id camera} {
    link_pins Local_I420_Preview/raw_$p J17_PCR1_DMA/raw_$p
}
foreach p {ready frame_done error transport_reset} {
    link_pins J17_PCR1_DMA/raw_$p Local_I420_Preview/raw_$p
}
create_bd_port -dir I -type clk -freq_hz 125000000 rx_clk
create_bd_port -dir I -from 7 -to 0 rx_data
foreach p {rx_dv rx_er} {create_bd_port -dir I $p}
foreach p {mdc phy_reset_n} {create_bd_port -dir O $p}
create_bd_port -dir IO mdio
foreach p {rx_clk rx_data rx_dv rx_er} {link_pins $p J17_PCR1_DMA/$p}
foreach p {mdc phy_reset_n mdio} {link_pins J17_PCR1_DMA/$p $p}

bus pcie_refclk USB4_Refclk_Buffer/REFCLK
link_pins pcie_perst_n USB4_Refclk_Buffer/perst_n
foreach p {sys_clk sys_clk_gt} {link_pins USB4_Refclk_Buffer/$p $ep/$p}
link_pins USB4_Refclk_Buffer/sys_rst_n $ep/sys_reset
bus $ep/pcie4_cfg_control PCIe_Control/PCIE_CONTROL
bus $ep/pcie4_cfg_status PCIe_Control/PCIE_STATUS
link_pins $ep/user_reset PCIe_Control/user_reset J17_PCR1_DMA/pcie_reset
link_pins $ep/user_lnk_up PCIe_Control/link_up
link_pins PCIe_Control/bme J17_PCR1_DMA/bme Local_I420_Preview/host_bme
foreach p {recovery_request requester_link_reset} {link_pins PCIe_Control/$p J17_PCR1_DMA/$p}
link_pins J17_PCR1_DMA/recovery_ack PCIe_Control/recovery_ack
foreach {p port} {CQ m_axis_cq RC m_axis_rc CC s_axis_cc RQ s_axis_rq} {bus $ep/$port J17_PCR1_DMA/$p}

# A single VIO probe group exposes handshake errors without extra board pins.
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 -set_param {
    CONFIG.C_NUM_PROBE_IN 4 CONFIG.C_NUM_PROBE_OUT 0
    CONFIG.C_PROBE_IN0_WIDTH 1 CONFIG.C_PROBE_IN1_WIDTH 1
    CONFIG.C_PROBE_IN2_WIDTH 1 CONFIG.C_PROBE_IN3_WIDTH 32
} preview_status
link_pins $store_clk preview_status/clk
link_pins Local_I420_Preview/error preview_status/probe_in0
link_pins Local_I420_Preview/enable preview_status/probe_in1
link_pins J17_PCR1_DMA/raw_error preview_status/probe_in2
link_pins frame_pool/stale_raw preview_status/probe_in3
