# Source only defines procedures. Load this project's matching bitstream and LTX
# first, then call ku040::start explicitly on the selected Hardware Manager device.
namespace eval ku040 {
    set root [file dirname [file normalize [info script]]]
    source [file join $root sccb.tcl]
    source [file join $root sensor.tcl]
    variable defaults {A {504 488} B {216 216} C {228 228} D {48 60}}
}

proc ku040::select_vio {device name} {
    set matches {}
    foreach core [get_hw_vios -quiet -of_objects $device] {
        if {$name in [split [get_property CELL_NAME $core] /]} {lappend matches $core}
    }
    if {[llength $matches] != 1} {error "Expected exactly one $name VIO. Check the selected device and LTX."}
    return [lindex $matches 0]
}

proc ku040::probe {core direction} {
    set probes [get_hw_probes -of_objects $core -filter "TYPE == vio_$direction"]
    if {[llength $probes] != 1} {error "Expected one packed $direction probe on $core, got $probes"}
    set_property [string toupper ${direction}_VALUE_RADIX] HEX $probes
    return [lindex $probes 0]
}

proc ku040::apply {core packed} {
    set_property OUTPUT_VALUE [format %05x $packed] [probe $core output]
    commit_hw_vio $core
}

proc ku040::counters {core} {
    # The watchdog can reset the video path briefly while capture is disarmed.
    # Sample again after a short delay if configuration is still in progress.
    set result {}
    set probe [probe $core input]
    for {set retry 0} {$retry < 3} {incr retry} {
        refresh_hw_vio $core
        set hex [get_property INPUT_VALUE $probe]
        if {![regexp {^[[:xdigit:]]+$} $hex]} {error "Cannot read PCam counters on $core"}
        set value [expr [format "0x%s" $hex]]
        set done [expr {($value >> 17) & 1}]
        set status [expr {($value >> 7) & 0x3ff}]
        if {$done} {break}
        after 10
    }
    if {!$done || ($status & 3) != 1} {
        error [format "ISP setup on %s failed, done=%d status=0x%03x" $core $done $status]
    }
    # Byte-domain snapshot order, MSB first, from camera_rx.v
    foreach shift {96 64 128} {lappend result [expr {($value >> $shift) & 0xffffffff}]}
    return $result
}

proc ku040::start {device {pattern 0} {pairs {}}} {
    variable defaults
    variable v
    variable in
    variable out
    variable controls
    if {[llength $device] != 1 || ![string match -nocase *xcku040* [get_property PART $device]]} {
        error "Select the KU040 device with this project's matching probes"
    }
    if {$pattern ni {0 1}} {error "Pattern must be 0 (camera) or 1 (color bars)"}
    set v [select_vio $device FMC_VIO]
    set in [probe $v input]
    set out [probe $v output]
    set config [dict merge $defaults $pairs]
    foreach letter {A B C D} {
        set core($letter) [select_vio $device ${letter}_Tap_VIO]
        foreach direction {input output} {probe $core($letter) $direction}
        lassign [dict get $config $letter] a b
        foreach tap [list $a $b] {
            if {![string is integer -strict $tap] || $tap < 0 || $tap > 511} {error "Tap out of range on $letter"}
        }
        set taps($letter) [expr {($b << 9) | $a}]
    }
    # First disarm all receivers, then power and initialize the four sensors.
    foreach letter {A B C D} {apply $core($letter) $taps($letter)}
    set controls 0
    setpower 0
    setpower 1
    foreach letter {A B C D} {pcam_sensor_start $pattern $letter 0}
    foreach letter {A B C D} {apply $core($letter) [expr {$taps($letter) | (1 << 18)}]}
    after 100
    foreach letter {A B C D} {
        apply $core($letter) $taps($letter)
        set before($letter) [counters $core($letter)]
    }
    after 1500
    set failures {}
    foreach letter {A B C D} {
        set deltas {}
        foreach x $before($letter) y [counters $core($letter)] {lappend deltas [expr {($y-$x) & 0xffffffff}]}
        lassign $deltas good bad errors
        puts "PCam $letter taps=[dict get $config $letter] good=$good bad=$bad errors=$errors"
        if {$good < 35 || $bad || $errors} {lappend failures $letter}
    }
    if {[llength $failures]} {error "Camera check failed on $failures. Receivers remain disarmed."}
    foreach letter {A B C D} {apply $core($letter) [expr {$taps($letter) | (1 << 19)}]}
    puts "Four PCam inputs armed. Verify packet reception on the SCU200."
}
