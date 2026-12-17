# Source in an open Hardware Manager session, then run scu200_camera::start.
# Loading this file defines commands only.
namespace eval scu200_camera {
    variable dir [file dirname [file normalize [info script]]]
}
source [file join $::scu200_camera::dir vio.tcl]

proc scu200_camera::table {name} {
    variable dir
    set file [open [file join $dir $name] r]
    try {
        set rows {}
        while {[gets $file line] >= 0} {
            if {[string match "#*" $line] || $line eq ""} {continue}
            if {![regexp {^[0-9a-fA-F]{4} [0-9a-fA-F]{2}$} $line]} {error "Invalid row in $name"}
            scan $line "%x %x" reg val
            # Delay streaming until the 960x540 patch and readback are complete.
            if {$name eq "ov5640-1080.regs" && $reg == 0x3008 && $val == 2} {continue}
            lappend rows $reg $val
        }
        return $rows
    } finally {close $file}
}

proc scu200_camera::check {reg expected {byte 0}} {
    variable cam
    set actual [register $reg]
    if {$byte} {set actual [expr {$actual >> 8}]}
    if {$actual != $expected} {
        error [format "%s register 0x%04x expected 0x%x, read 0x%x" $cam $reg $expected $actual]
    }
}

proc scu200_camera::wait_reset {asserted} {
    for {set i 0} {$i < 100} {incr i} {
        if {[sample bank] == $asserted} {return}
        after 10
    }
    error "Shared MIPI reset did not reach $asserted"
}

proc scu200_camera::prepare_mipi {j31 j26} {
    variable cam
    set cam j31
    drive j31 1
    after 100
    check 0x0016 0x0477
    register 0x0100 0
    foreach {reg val} $j31 {register $reg $val}
    register 0x030e 0 150
    register 0x0820 7 8 0 0
    register 0x0112 12 12
    register 0x0309 12
    register 0x3f0d 1
    register 0x0342 0x2e 0xe0
    register 0x0340 0x09 0x1e
    register 0x0202 0x07 0xd0
    register 0x0204 0x03 0xa0
    register 0x020e 0x01 0
    foreach {reg expected} {0x034c 2028 0x034e 1080 0x0202 2000 0x0204 928 0x020e 256} {
        check $reg $expected
    }
    check 0x0100 0 1
    puts "J31 IMX477 in standby, RAW12 2028x1080"

    set cam j26
    drive j26 1
    after 200
    check 0x0000 0x0219
    foreach {reg val} $j26 {register $reg $val}
    check 0x016c 2028
    check 0x016e 1080
    check 0x0100 0 1
    # Prime LP-11 while the common CSI receiver bank is still held in reset.
    register 0x0100 1
    after 1
    register 0x0100 0
    after 1
    check 0x0100 0 1
    puts "J26 IMX219 in standby, RAW10 2028x1080"
}

proc scu200_camera::start_dvp {rows} {
    variable cam
    set cam dvp
    # Bit 3 sets UYVY and bit 0 releases the OV5640 reset.
    drive dvp 8
    drive dvp 9
    after 200
    check 0x300a 0x5640
    register 0x3008 0x82
    after 50
    register 0x3008 0x42
    foreach {reg value} $rows {register $reg $value}
    foreach {reg value} {
        0x300e 0x58 0x4300 0x3f 0x501f 0x00
        0x3814 0x31 0x3815 0x31 0x3820 0x41 0x3821 0x07
        0x3808 0x03 0x3809 0xc0 0x380a 0x02 0x380b 0x1c
        0x380c 0x07 0x380d 0x68 0x380e 0x03 0x380f 0x04
        0x3a02 0x03 0x3a03 0x00 0x3a14 0x03 0x3a15 0x00
    } {register $reg $value}
    register 0x5001 [expr {([register 0x5001] >> 8) | 0x20}]
    register 0x3a00 [expr {([register 0x3a00] >> 8) & ~4}]
    check 0x4300 0x3f 1
    foreach {reg expected} {0x3808 960 0x380a 540 0x380c 1896 0x380e 772} {check $reg $expected}
    register 0x3008 2
    after 500
    puts "PMOD OV5640 started, UYVY 960x540"
}

proc scu200_camera::start {} {
    variable cam
    set j31 [concat [table common.regs] [table 2028x1080.regs]]
    set j26 [table imx219.regs]
    set dvp [table ov5640-1080.regs]
    bind_vios
    drive bank 0
    try {
        wait_reset 1
        prepare_mipi $j31 $j26
        wait_reset 1
        drive bank 1
        after 25
        wait_reset 0
        foreach cam {j26 j31} {
            register 0x0100 1
            check 0x0100 1 1
            if {$cam eq "j26"} {after 100}
        }
        wait_reset 0
        set cam j26
        register 0x0157 208
        check 0x0157 208 1
        puts "MIPI sensors started, J26 analog gain code 208"
    } on error {message options} {
        catch {drive bank 0}
        return -options $options $message
    }
    try {
        start_dvp $dvp
    } on error {message options} {
        catch {drive dvp 8}
        return -options $options $message
    }
    puts "SCU200 sensor configuration completed"
}
