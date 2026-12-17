# Source this file in Vivado Hardware Manager for the four-lane J31 demo.
# Sourcing defines commands only. The public entry point is imx::snapshot.
namespace eval imx {variable master ""}
source [file join [file dirname [info script]] video.tcl]
source [file join [file dirname [info script]] sensor.tcl]

proc imx::transfer {address words {write_value ""}} {
    variable master
    if {$master eq ""} {error "Select the demo device with imx::snapshot first"}
    if {$address % 4 || $words < 1 || $words > 256 || ($address & 4095)+4*$words > 4096} {
        error "Invalid JTAG AXI burst"
    }
    set args [list -type read]
    if {$write_value ne ""} {
        set args [list -type write -data [format %08x [expr {$write_value & 0xffffffff}]]]
    }
    set t [create_hw_axi_txn imx477_word $master -address [format %08x $address] -len $words {*}$args]
    try {
        run_hw_axi $t
        if {$write_value ne ""} {return}
        set hex [string map {_ "" " " ""} [get_property DATA $t]]
        if {[string length $hex] != 8*$words || ![string is xdigit -strict $hex]} {
            error [format "Incomplete AXI read at %08x" $address]
        }
        return [string tolower $hex]
    } finally {delete_hw_axi_txn $t}
}
proc imx::wr {address value} {transfer $address 1 $value}
proc imx::rd {address} {return [scan [transfer $address 1] %llx]}

# Infer the word order in Vivado's DATA display using scratch just beyond
# this demo's only frame slot. Restore both words before the camera starts.
proc imx::burst_order {} {
    variable frame
    set a [expr {$frame+0x340000}]
    set b [expr {$a+4}]
    set beforeA [rd $a]
    set beforeB [rd $b]
    try {
        wr $a 0x12345678
        wr $b 0x9abcdef0
        switch -exact -- [transfer $a 2] {
            9abcdef012345678 {return last_first}
            123456789abcdef0 {return first_first}
            default {error "LPDDR5 two-word scratch test failed"}
        }
    } finally {wr $a $beforeA; wr $b $beforeB}
}
proc imx::bytes {hex order} {
    if {$order eq "last_first"} {return [string reverse [binary format H* $hex]]}
    if {$order ne "first_first"} {error "Invalid word order"}
    # Convert each big-endian word string to little-endian bytes.
    binary scan [binary format H* $hex] I* words
    return [binary format i* $words]
}

# Read 1 KiB aligned bursts, returning native planes without stride padding.
proc imx::download {order} {
    variable frame
    set image ""
    set address $frame
    foreach {plane rows stride active} {Y 1080 2048 2028 U 540 1024 1014 V 540 1024 1014} {
        puts "Reading $plane plane via JTAG"
        for {set row 0} {$row < $rows} {incr row} {
            set line ""
            for {set i 0} {$i < $stride} {incr i 1024} {
                append line [bytes [transfer $address 256] $order]
                incr address 1024
            }
            append image [string range $line 0 [expr {$active-1}]]
        }
    }
    if {[string length $image] != 3285360 || $address != $frame + 0x32a000} {error "Invalid I420 size"}
    return $image
}

proc imx::snapshot {device path} {
    variable master
    variable gpio
    variable rx
    if {[file exists $path]} {error "Choose a new file path"}
    if {[llength $device]!=1 || ![string match -nocase "*su200p*" [get_property PART $device]]} {
        error "Select the SCU200 device programmed with imx477_ip_only_4lane_wrapper"
    }
    set axes [get_hw_axis -of_objects $device]
    if {[llength $axes] != 1} {error "Expected exactly one JTAG to AXI Master on the selected device"}
    set master [lindex $axes 0]
    try {
        reset_hw_axi $master
        require_four_lanes
        set deadline [expr {[clock milliseconds]+5000}]
        while {!([rd [expr {$gpio+8}]] & 1)} {
            if {[clock milliseconds] > $deadline} {error "LPDDR5 calibration timed out"}
            after 20
        }
        set order [burst_order]
        prepare
        try {
            configure
            set before [data_lanes]
            try {
                stream 1
                lassign [wait_frame] status irq
            } finally {
                stream 0
            }
            # Sample counters with the sensor stopped and receiver still enabled.
            verify_frame $before $status $irq
        } finally {
            wr $rx 0
        }
        set image [download $order]
        set f [open $path {WRONLY CREAT EXCL}]
        try {
            fconfigure $f -translation binary -encoding binary
            puts -nonewline $f $image
        } finally {close $f}
        puts "Saved 2028 x 1080 I420 to $path"
    } finally {set master ""}
}
