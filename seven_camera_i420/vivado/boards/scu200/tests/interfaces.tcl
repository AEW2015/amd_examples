# Run in a new scratch folder, supplying the generated project directory.
# This elaborates the actual RTL and Vivado netlist at catalog IP boundaries.
# The temporary catalog declarations never enter the generated project.
if {[llength $argv] != 1 || [file exists catalog_declarations.v]} {
    error "Run in a fresh scratch directory with -tclargs PROJECT_DIRECTORY"
}
set_param general.maxThreads 2
set project [file normalize [lindex $argv 0]]
set root [file normalize [file join [file dirname [info script]] ..]]
set gen [file join $project scu200_catalog.gen sources_1 bd scu200_catalog]
open_project [file join $project scu200_catalog.xpr]
open_bd_design [get_files scu200_catalog.bd]
validate_bd_design
report_ip_status -file ip_status.rpt
puts "SCU200_LOCKED_IPS [get_ips -quiet -filter {IS_LOCKED == 1}]"
puts "SCU200_LOCKED_REFS [get_bd_cells -quiet -hierarchical -filter {IS_LOCKED == 1}]"
# Materialize only externally visible module interfaces directly from BD metadata.
# Include every custom module, its actual Vivado wrappers and the complete outer netlist.
set f [open [file join [pwd] catalog_declarations.v] w]
set qty 0
set refs {}
foreach cell [get_bd_cells -hierarchical -filter {TYPE != hier}] {
    if {[string match "xilinx.com:module_ref:*" [get_property VLNV $cell]]} {
        set mod scu200_catalog_[get_property NAME $cell]_0
        set wrapper [glob -directory [file join $gen ip $mod synth] $mod.v $mod.sv]
        if {[llength $wrapper] != 1} {error "Missing or ambiguous RTL wrapper $mod"}
        lappend refs $wrapper
        continue
    }
    if {![string match "xilinx.com:ip:*" [get_property VLNV $cell]]} {continue}
    incr qty
    set name [get_property NAME $cell]
    set module scu200_catalog_${name}_0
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
if {$qty != 44} {error "Expected 44 catalog blocks, got $qty"}
puts "SCU200_CATALOG_INTERFACES $qty"
close_project
create_project -in_memory -part xcsu200p-sbva1024-2-e
set_property XPM_LIBRARIES {XPM_FIFO XPM_CDC XPM_MEMORY} [current_project]
read_verilog [file join [pwd] catalog_declarations.v]
foreach dir {rtl rtl/network rtl/isp} {
    foreach src [glob -directory [file join $root $dir] *.v *.sv] {
        if {[file extension $src] eq ".sv"} {read_verilog -sv $src} else {read_verilog $src}
    }
}
if {[llength $refs] != 18} {error "Expected 18 RTL instances"}
foreach wrapper $refs {
    if {[file extension $wrapper] eq ".sv"} {read_verilog -sv $wrapper} else {read_verilog $wrapper}
}
read_verilog [file join $gen synth scu200_catalog.v]
read_verilog [file join $gen hdl scu200_catalog_wrapper.v]
synth_design -rtl -name rtl_1 -top scu200_catalog_wrapper -part xcsu200p-sbva1024-2-e
puts "SCU200_RTL_INTERFACES_PASS ports=[llength [get_ports]]"
close_design
close_project
exit
