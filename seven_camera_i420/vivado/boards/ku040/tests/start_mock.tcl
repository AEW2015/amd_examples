# No Vivado connection. Mock the five packed VIO cores and sensor transactions.
source [file join [file dirname [file normalize [info script]]] .. control start.tcl]
proc get_hw_vios {args} {return {FMC_VIO A_Tap_VIO B_Tap_VIO C_Tap_VIO D_Tap_VIO}}
proc get_hw_probes {args} {return [lindex $args 1]}
proc refresh_hw_vio {core} {incr ::count($core)}
proc get_property {prop obj} {
    switch -- $prop {
        CELL_NAME {return "ku040_catalog_i/PCam/$obj/inst"}
        PART {return xcku040}
        INPUT_VALUE {
            set status [expr {[info exists ::bad] ? 0xfe : 0xd9}]
            set flags [expr {(1 << 17) | ($status << 7)}]
            return [format %x [expr {45*$::count($obj)}]][string repeat 0 16][format %08x $flags]
        }
        default {error "Unsupported property $prop"}
    }
}
proc set_property {name value obj} {
    if {$name eq "OUTPUT_VALUE"} {set ::last($obj) [scan $value %x]}
}
proc commit_hw_vio {obj} {}
proc ku040::pcam_sensor_start {pattern letter cycle} {lappend ::sensors $letter}
proc ku040::after {ms} {}
ku040::start mock_device
if {$sensors ne {A B C D} || $last(FMC_VIO) != 4} {error "Incorrect sensor power or start order"}
dict for {letter pair} $ku040::defaults {
    lassign $pair a b
    if {$last(${letter}_Tap_VIO) != ((1 << 19) | ($b << 9) | $a)} {error "Wrong tap controls for $letter"}
}
puts "PASS startup mock with four armed sensors and expected packed taps"

set ::bad 1
if {![catch {ku040::counters A_Tap_VIO} reason] || ![string match "*ISP setup*" $reason]} {
    error "A bad traffic generator readback must reject capture"
}
puts "PASS failed ISP setup reported before arming"
