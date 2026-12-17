# Run from an empty scratch directory in Vivado batch mode.
set tests [file dirname [file normalize [info script]]]
set here [file normalize [file join $tests ../..]]
set_param general.maxThreads 2
create_project reader_test ./reader_test -part xcsu200p-sbva1024-2-e
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
set_property target_language Verilog [current_project]
source [file join $here reader_config.tcl]
foreach name {axi_datamover axis_data_fifo} module {dram_to_stream rows} cfg [list $read_dma_config $line_fifo_config] {
    create_ip -name $name -vendor xilinx.com -library ip -module_name $module
    set ip [get_ips $module]
    set_property -dict $cfg $ip
    confirm_read_config $ip $cfg
    generate_target simulation $ip
}
add_files -norecurse [file join $here rtl scu200_raw_preview_reader.v]
add_files -fileset sim_1 -norecurse [file join $tests reader_tb.sv]
set_property top reader_tb [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
update_compile_order -fileset sim_1
launch_simulation -simset sim_1 -mode behavioral
run all
if {[get_value -radix unsigned /reader_tb/passed] ne "1"} {error "Reader test failed"}
close_sim
close_project
puts "SCU200_READER_TEST_PASS"
