set_param general.maxThreads 2
set root [pwd]
set tb [file join [file dirname [file normalize [info script]]] writer_native.sv]
set mode [lindex $argv 0]
if {$mode ni {{} simulate simulate-swapped}} {error "Invalid writer test mode"}
create_project writer_sim [file join $root writer-sim] -part xcsu200p-sbva1024-2-e
set definition [lindex [get_ipdefs -filter {NAME == v_frmbuf_wr}] end]
create_ip -vlnv $definition -module_name imx477_writer
set writer [get_ips imx477_writer]
set config {
    CONFIG.SAMPLES_PER_CLOCK 2 CONFIG.MAX_DATA_WIDTH 12
    CONFIG.MAX_COLS 2048 CONFIG.MAX_ROWS 1080 CONFIG.HAS_Y_U_V8_420 1 CONFIG.HAS_RGB8 0
}
set_property -dict $config $writer
foreach {key expected} $config {
    if {[get_property $key $writer] ne $expected} {error "Writer configuration reverted: $key"}
}
if {[get_property CONFIG.AXIMM_DATA_WIDTH $writer] != 128} {error "Expected 128-bit AXI-MM"}
generate_target all $writer
add_files -fileset sim_1 -norecurse $tb
if {$mode eq "simulate-swapped"} {
    set_property verilog_define {LAB_SWAP_UV} [get_filesets sim_1]
}
set_property TOP planar_writer_tb [get_filesets sim_1]
set_property xsim.elaborate.mt_level 2 [get_filesets sim_1]
update_compile_order -fileset sim_1
launch_simulation -simset sim_1 -mode behavioral
run all
if {[get_value -radix unsigned /planar_writer_tb/passed] ne "1"} {error "Writer verification failed"}
close_sim
close_project
