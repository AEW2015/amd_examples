# A camera cannot be paused by downstream TREADY. The adapter preserves a
# valid prefix and marks failed frames. The catalog FIFO crosses the clocks.
proc camera_crossing {cdc source_clk store_clk} {
    set channel [string range $cdc 0 end-[string length _word_cdc]]
    set fifo ${channel}_AXIS_FIFO
    block $cdc camera_word_cdc
    # 164 bits rounded to whole AXI bytes. FIFO_MODE 1 streams individual
    # words, so the abort marker does not depend on receipt of a packet end.
    set settings {
        CONFIG.TDATA_NUM_BYTES 21 CONFIG.IS_ACLK_ASYNC 1
        CONFIG.FIFO_MODE 1 CONFIG.FIFO_DEPTH 64
        CONFIG.FIFO_MEMORY_TYPE block CONFIG.SYNCHRONIZATION_STAGES 3
    }
    set cell [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_data_fifo:2.0 -set_param $settings $fifo]
    foreach {key value} $settings {
        if {[get_property $key $cell] ne $value} {error "$fifo failed to apply $key=$value"}
    }
    bus $cdc/M_WORD $fifo/S_AXIS
    bus $fifo/M_AXIS $cdc/S_WORD
    link_pins $source_clk $fifo/s_axis_aclk
    link_pins $store_clk $fifo/m_axis_aclk
    link_pins $cdc/fifo_aresetn $fifo/s_axis_aresetn
    return $cell
}
