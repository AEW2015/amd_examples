# Run after build.tcl and check_project.py, with the project closed in the GUI.
set root [file dirname [file normalize [info script]]]
set project [file join $root project]
if {[llength $argv] > 1} {error "Expected an optional project directory"}
if {[llength $argv]} {set project [file normalize [lindex $argv 0]]}
set name imx477_ip_only_4lane
set artifacts [file join $root build]
file mkdir $artifacts
set_param general.maxThreads 4
open_project [file join $project $name.xpr]
if {[get_property board_part [current_project]] ne "xilinx.com:scu200_p:part0:1.1"} {error "Board mismatch"}
if {[get_property top [get_filesets sources_1]] ne "${name}_wrapper"} {error "Top mismatch"}
open_bd_design [get_files $name.bd]
source [file join $root verify.tcl]
report_ip_status -file [file join $artifacts ip.rpt]
launch_runs impl_1 -to_step write_bitstream -jobs 2
wait_on_run impl_1
set run [get_runs impl_1]
if {![string match "*write_bitstream Complete*" [get_property STATUS $run]]} {
    error "Implementation incomplete. Check the impl_1 log."
}
open_run impl_1
report_timing_summary -report_unconstrained -file [file join $artifacts timing.rpt]
report_drc -file [file join $artifacts drc.rpt]
report_utilization -file [file join $artifacts utilization.rpt]
report_io -file [file join $artifacts io.rpt]
report_route_status -file [file join $artifacts route.rpt]
report_clocks -file [file join $artifacts clocks.rpt]
set images [glob -directory [get_property DIRECTORY $run] *.pdi]
if {[llength $images] != 1} {error "Expected one programming image"}
write_debug_probes -force [file join $artifacts j31.ltx]
file copy -force [lindex $images 0] [file join $artifacts j31.pdi]
cd $artifacts
exec sha256sum j31.pdi j31.ltx > image.sha256
puts "J31_BUILD_COMPLETE $artifacts"
close_project
