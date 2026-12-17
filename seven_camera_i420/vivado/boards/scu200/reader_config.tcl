# One 256-bit read stream. Six 4 MiB slots all lie below 4 GiB.
# The FIFO holds at least one whole Y line (60 beats) until its status arrives.
set read_dma_config {
    CONFIG.c_enable_s2mm 0 CONFIG.c_enable_mm2s 1
    CONFIG.c_addr_width 32 CONFIG.c_m_axi_mm2s_data_width 256
    CONFIG.c_m_axis_mm2s_tdata_width 256 CONFIG.c_mm2s_burst_size 16
    CONFIG.c_mm2s_btt_used 23 CONFIG.c_mm2s_stscmd_is_async false
}
set line_fifo_config {
    CONFIG.TDATA_NUM_BYTES 32 CONFIG.FIFO_DEPTH 128 CONFIG.FIFO_MODE 2
    CONFIG.HAS_TKEEP 1 CONFIG.HAS_TLAST 1 CONFIG.FIFO_MEMORY_TYPE block
}
proc confirm_read_config {cell settings} {
    foreach {key expected} $settings {
        set actual [get_property $key $cell]
        if {$actual ne $expected} {error "$cell $key expected $expected, got $actual"}
    }
}
