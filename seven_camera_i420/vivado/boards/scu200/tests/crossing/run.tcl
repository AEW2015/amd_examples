# Run from Vivado batch in a temporary directory, using a fresh output folder.
set test_dir [file dirname [file normalize [info script]]]
set root [file normalize [file join $test_dir ../..]]
if {[llength $argv] != 1} {error "Expected a new project directory"}
set directory [file normalize [lindex $argv 0]]
if {[file exists $directory]} {error "Use an empty, new project path"}
set_param general.maxThreads 2
create_project crossing_test $directory -part xcsu200p-sbva1024-2-e
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
add_files -norecurse [file join $root rtl camera_word_cdc.sv]
update_compile_order -fileset sources_1
create_bd_design crossing_dut

# Equivalent helpers for an isolated single-camera test BD.
proc block {name ref} {create_bd_cell -type module -reference $ref $name}
proc bus {src dst} {connect_bd_intf_net [get_bd_intf_pins $src] [get_bd_intf_pins $dst]}
proc link_pins {src dst} {
    if {[string first / $src] < 0} {set driver [get_bd_ports $src]} else {set driver [get_bd_pins $src]}
    connect_bd_net $driver [get_bd_pins $dst]
}
source [file join $root crossing.tcl]
foreach name {source_clk store_clk} hz {100000000 125000000} {
    create_bd_port -dir I -type clk -freq_hz $hz $name
}
set rst [create_bd_port -dir I -type rst store_reset]
set_property CONFIG.POLARITY ACTIVE_HIGH $rst
set_property CONFIG.ASSOCIATED_RESET store_reset [get_bd_ports store_clk]
set fifo [camera_crossing J31_word_cdc source_clk store_clk]
foreach pin {source_clk store_clk store_reset} {link_pins $pin J31_word_cdc/$pin}
foreach prefix {in out} direction {I O} {
    foreach name {valid sof eol fault metadata_valid data frame_id ticks} width {1 1 1 1 1 32 64 64} {
        set dim {}
        if {$width > 1} {set dim [list -from [expr {$width-1}] -to 0]}
        set port [create_bd_port -dir $direction {*}$dim ${prefix}_$name]
        connect_bd_net $port [get_bd_pins J31_word_cdc/${prefix}_$name]
    }
}
connect_bd_net [create_bd_port -dir O overflow_seen] [get_bd_pins J31_word_cdc/overflow_seen]
validate_bd_design
save_bd_design
foreach {key expected} {
    TDATA_NUM_BYTES 21 IS_ACLK_ASYNC 1 FIFO_DEPTH 64 FIFO_MODE 1
    FIFO_MEMORY_TYPE block SYNCHRONIZATION_STAGES 3
} {
    set value [get_property CONFIG.$key $fifo]
    if {$value ne $expected} {error "Unexpected $key after propagation, got $value"}
    puts "CROSSING_CHECK $key=$value"
}
generate_target simulation [get_files crossing_dut.bd]
add_files -fileset sim_1 -norecurse [file join $test_dir crossing_tb.sv]
set_property top crossing_tb [get_filesets sim_1]
update_compile_order -fileset sim_1
close_project
puts "SCU200_CROSSING_GENERATED"
