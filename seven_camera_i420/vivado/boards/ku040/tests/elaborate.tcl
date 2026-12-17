# Run in a new scratch folder, supplying the generated project directory.
# This elaborates the actual RTL and Vivado netlist at catalog IP boundaries.
# The temporary catalog declarations never enter the generated project.
if {[llength $argv] != 1 || [file exists catalog_declarations.v]} {
    error "Run in a fresh scratch directory with -tclargs PROJECT_DIRECTORY"
}
set_param general.maxThreads 2
set project [file normalize [lindex $argv 0]]
set root [file normalize [file join [file dirname [info script]] ..]]
set gen [file join $project ku040_catalog.gen sources_1 bd ku040_catalog]
open_project [file join $project ku040_catalog.xpr]
open_bd_design [get_files ku040_catalog.bd]
validate_bd_design
report_ip_status -file ip_status.rpt
puts "KU040_LOCKED_IPS [get_ips -quiet -filter {IS_LOCKED == 1}]"
puts "KU040_LOCKED_REFS [get_bd_cells -quiet -hierarchical -filter {IS_LOCKED == 1}]"
# Materialize only externally visible module interfaces directly from BD metadata.
# Include every custom module, its actual Vivado wrappers and the complete outer netlist.
set f [open [file join [pwd] catalog_declarations.v] w]
set qty 0
foreach cell [get_bd_cells -hierarchical -filter {TYPE != hier}] {
    if {![string match "xilinx.com:ip:*" [get_property VLNV $cell]]} {continue}
    incr qty
    set name [get_property NAME $cell]
    set module ku040_catalog_${name}_0
    if {![file exists [file join $gen ip $module]]} {error "Missing generated IP $module"}
    set pins {}
    foreach pin [get_bd_pins -of_objects $cell] {
        set dir [dict get {I input O output IO inout} [get_property DIR $pin]]
        set width ""
        if {[get_property LEFT $pin] ne ""} {set width [format {[%s:%s]} [get_property LEFT $pin] [get_property RIGHT $pin]]}
        lappend pins "$dir wire $width [get_property NAME $pin]"
    }
    puts $f "(* black_box = 1 *) module $module ([join $pins ,]); endmodule"
}
close $f
if {$qty != 27} {error "Expected 27 catalog blocks, got $qty"}
puts "KU040_CATALOG_INTERFACES $qty"
close_project
create_project -in_memory -part xcku040-fbva676-1-c
set_property XPM_LIBRARIES {XPM_FIFO XPM_CDC XPM_MEMORY} [current_project]
read_verilog [file join [pwd] catalog_declarations.v]
read_verilog [glob [file join $root rtl *.v]]
read_verilog -sv [glob [file join $root rtl *.sv]]
set refs [glob [file join $gen ip * synth *.sv]]
if {[llength $refs] != 13} {error "Expected 13 RTL instances"}
read_verilog -sv $refs
read_verilog [file join $gen synth ku040_catalog.v]
read_verilog [file join $gen hdl ku040_catalog_wrapper.v]
synth_design -rtl -name rtl_1 -top ku040_catalog_wrapper -part xcku040-fbva676-1-c
puts "KU040_RTL_INTERFACES_PASS ports=[llength [get_ports]]"
close_design
close_project
exit
