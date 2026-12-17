# Reopen the actual project, inspect the generated IPs and check the two
# address windows per camera. No synthesis or hardware commands are used.
if {[llength $argv] != 1} {error "Use -tclargs PROJECT_DIRECTORY"}
set project [file normalize [lindex $argv 0]]
open_project [file join $project ku040_catalog.xpr]
open_bd_design [get_files ku040_catalog.bd]
validate_bd_design
report_ip_status -file ip_status.rpt
foreach obj [list [get_ips -quiet -filter {IS_LOCKED == 1}] [get_bd_cells -quiet -hierarchical -filter {IS_LOCKED == 1}]] {
    if {[llength $obj]} {error "Locked IP or RTL references $obj"}
}
set catalog 0
set refs 0
foreach cell [get_bd_cells -hierarchical -filter {TYPE != hier}] {
    if {[string match "xilinx.com:ip:*" [get_property VLNV $cell]]} {incr catalog} else {incr refs}
    foreach pin [get_bd_pins -quiet -of_objects $cell -filter {DIR == I}] {
        if {![llength [get_bd_nets -quiet -of_objects $pin]] && ![llength [get_bd_intf_pins -quiet -of_objects $pin]]} {
            error "Unconnected input $pin"
        }
    }
}
if {$catalog != 27 || $refs != 13} {error "Unexpected cell counts $catalog, $refs"}
foreach letter {A B C D} {
    set init PCam_$letter/${letter}_ISP_Init
    foreach {i expected} {1 0 2 65536} {
        set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces $init/Reg$i]]
        if {[llength $seg] != 1 || [get_property OFFSET $seg] != $expected || [get_property RANGE $seg] != 65536} {
            error "$init channel $i address mismatch $seg"
        }
        puts "ISP_ADDRESS $init channel=$i [get_property OFFSET $seg] [get_property RANGE $seg]"
    }
}
puts "KU040_CATALOG_REOPEN_PASS catalog=$catalog rtl=$refs"
close_project
