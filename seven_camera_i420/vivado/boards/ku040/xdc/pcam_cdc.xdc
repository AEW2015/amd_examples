# The sensor clock is independent. Leave the XPM FIFO's CDC constraints intact.
set_false_path -to [get_pins -hier -regexp {^.*/receiver/(req_sync|ack_sync|clk_observe|active_observe)_reg\[0\]/D$}]
set_false_path -to [get_pins -hier -regexp {^.*/receiver/reset_sync_reg\[[01]\]/PRE$}]
# Snapshot data are held from acknowledgment through the next request.
# Bound propagation to one codec cycle before the synchronized ack is observed.
set_max_delay -datapath_only 8.0 \
    -from [get_cells -hier -regexp {^.*/receiver/snap_.*_reg\[[0-9]+\]$}] \
    -to [get_cells -hier -regexp {^.*/receiver/(t2|p2|l2|e2|ok2|b2|line_crc)_reg\[[0-9]+\]$}]
