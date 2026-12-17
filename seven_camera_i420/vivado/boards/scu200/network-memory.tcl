# Ring of 64 independent 1 KiB records. Native addresses index the words of
# each port. The queue samples the next 256-bit beat after one read clock.
# Set both B widths explicitly even though only its read port is exposed.
# The BMG simulation model derives its address divisor from their ratio.
set j17_cfg {
    CONFIG.Memory_Type Simple_Dual_Port_RAM
    CONFIG.Write_Width_A 64 CONFIG.Write_Depth_A 8192
    CONFIG.Write_Width_B 256 CONFIG.Read_Width_B 256
    CONFIG.Enable_A Use_ENA_Pin CONFIG.Enable_B Use_ENB_Pin
    CONFIG.Register_PortB_Output_of_Memory_Primitives false
    CONFIG.Register_PortB_Output_of_Memory_Core false
    CONFIG.Use_RSTB_Pin false CONFIG.Assume_Synchronous_Clk false
    CONFIG.Use_Byte_Write_Enable false CONFIG.use_bram_block Stand_Alone
}
set j17_memory [create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen \
    -set_param $j17_cfg J17_Packet_Memory]
foreach {key expected} $j17_cfg {
    if {![string equal -nocase [get_property $key $j17_memory] $expected]} {
        error "Unexpected J17 packet memory parameter $key. Expected $expected."
    }
}
bus J17_PCR1_DMA/J17_WRITE J17_Packet_Memory/BRAM_PORTA
bus J17_PCR1_DMA/J17_READ J17_Packet_Memory/BRAM_PORTB
