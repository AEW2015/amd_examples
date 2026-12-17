# Run only in a fresh tclsh, with no FPGA or Vivado required.
if {[llength [info commands imx::wr]] || [llength [info commands imx::rd]]} {
    error "Use a fresh tclsh for the mock"
}
source [file join [file dirname [file normalize [info script]]] sensor.tcl]
namespace eval imx {
    variable registers [dict create 22 4 23 0x77]
    variable writes {}
    variable fifo {}
    variable rx {}
    variable busy 0
    variable event 0
    variable power 0
    variable control 0
    variable depth 0
    variable fault ""
    variable stuck_reg -1
    variable stuck_value 0
    variable read_count 0
}
proc imx::assert {condition message} {
    if {![uplevel 1 [list expr $condition]]} {error $message}
}
proc imx::wr {addr word} {
    variable stuck_reg
    variable stuck_value
    variable power
    variable depth
    variable control
    variable fifo
    variable rx
    variable event
    variable busy
    variable registers
    variable writes
    variable fault
    variable read_count
    set addr [format %08x $addr]
    switch -- $addr {
        40000000 {
            assert {$word == 1} "Incorrect power or LED state"
            set power 1
        }
        40800040 {
            assert {$power && $word == 10} "Wrong IIC initialization"
            set control 0
            set fifo {}
            set rx {}
            set busy 0
            set event 0
        }
        40800120 {set depth $word}
        40800100 {
            set control $word
            if {$word & 2} {set fifo {}}
        }
        40800020 {set event [expr {$event ^ $word}]}
        40800108 {
            assert {$control == 1 && $power && $depth == 15 && !$busy && ![llength $rx]} "IIC unavailable"
            assert {$event == 0} "IRQ left pending"
            lappend fifo [expr {int($word)}]
            if {!($word & 512)} {return}
            set busy 1
            assert {[lindex $fifo 0] == 0x134 && [llength $fifo] >= 4} "Missing IMX477 address"
            set reg [expr {([lindex $fifo 1] << 8) | [lindex $fifo 2]}]
            if {$fault eq "nack"} {set event 2; return}
            if {$fault eq "arb"} {set event 1; return}
            if {[lindex $fifo 3] == 0x135} {
                assert {[llength $fifo] == 5 && [lindex $fifo end] == 0x202} "Wrong repeated START/STOP"
                incr read_count
                foreach index [list $reg [expr {$reg+1}]] {
                    lappend rx [expr {[dict exists $registers $index] ? [dict get $registers $index] : 0}]
                }
                if {$fault eq "short"} {set rx [lrange $rx 0 0]}
                if {$fault eq "long"} {lappend rx 0}
                set event 2
            } else {
                foreach val [lrange $fifo 3 end] {
                    set byte [expr {$val & 255}]
                    # A stuck register acknowledges the IIC write but retains a bad value.
                    dict set registers $reg [expr {$reg == $stuck_reg ? $stuck_value : $byte}]
                    lappend writes $reg $byte
                    incr reg
                }
            }
        }
        default {error "Unexpected write $addr"}
    }
}
proc imx::rd {addr} {
    variable event
    variable busy
    variable rx
    variable fault
    switch -- [format %08x $addr] {
        40800020 {return $event}
        40800104 {
            if {$busy} {
                if {$fault ne "hang"} {set busy 0}
                return 0x44
            }
            return [expr {[llength $rx] ? 0x80 : 0xc0}]
        }
        4080010c {
            assert {[llength $rx] > 0} "Read empty RX FIFO"
            set value [lindex $rx 0]
            set rx [lrange $rx 1 end]
            return $value
        }
        default {error "Unexpected read $addr"}
    }
}
proc imx::exercise_sensor {} {
    variable stuck_reg
    variable stuck_value
    variable registers
    variable writes
    variable read_count
    variable fault
    assert {![llength $writes]} "Unexpected sensor activity on source"
    prepare
    set expected [concat [list 256 0] [sensor_table common.regs] [sensor_table 2028x1080.regs]]
    assert {[llength $expected] == 790 && [lrange $writes 0 789] eq $expected} "Table or order mismatch"
    assert {[dict get $registers 256] == 0} "Sensor left standby"
    assert {$read_count == 21} "Wrong number of standby readbacks"
    assert {[llength $writes] == 830} "Wrong number of bytes programmed"
    foreach {addr value} {
        0x0112 12 0x0113 12 0x0114 3 0x0136 24 0x0137 0
        0x0309 12 0x030b 4 0x030d 2 0x030e 0 0x030f 150 0x0808 0
        0x0820 7 0x0821 8 0x0822 0 0x0823 0 0x3f0d 1
    } {
        assert {[dict get $registers [expr {int($addr)}]] == $value} "Unexpected four-lane value for $addr"
    }
    foreach state {1 0} {
        stream $state
        assert {[dict get $registers 256] == $state} "Stream state mismatch"
    }
    # Reject stale two-lane settings, fixed D-PHY timing and a corrupt rate.
    foreach {stuck_reg stuck_value expected} {
        0x0114 1 0x0114
        0x030b 2 0x030b
        0x0808 2 0x0808
        0x030f 75 0x030e
        0x0820 14 0x0820
        0x0823 1 0x0822
    } {
        set writes {}
        if {![catch prepare why] || ![string match "IMX477 $expected expected *" $why]} {
            error "Bad register $stuck_reg was not detected, result $why"
        }
        assert {[dict get $registers 256] == 0} "Sensor left standby after a register error"
        foreach {addr byte} $writes {
            assert {$addr != 0x0100 || $byte == 0} "Stream started despite a register error"
        }
    }
    set stuck_reg -1
    foreach {fault command pattern} {
        nack {sensor_reg 0x0100 1} {*write NACK*}
        nack {sensor_reg 0x0016} {*address NACK*}
        arb {sensor_reg 0x0016} {*lost arbitration*}
        short {sensor_reg 0x0016} {*short read*}
        long {sensor_reg 0x0016} {*excess data*}
        hang {sensor_reg 0x0016} {*timeout*}
    } {
        iic_init
        if {![catch $command why] || ![string match $pattern $why]} {error "$fault not detected, result $why"}
    }
    set fault ""
    dict set registers 23 0x70
    set writes {}
    if {![catch prepare why] || ![string match {*expected 0x0477*} $why] || [llength $writes]} {
        error "Sensor ID check missing"
    }
    puts "PASS IMX477 AXI IIC model, 394 table writes, four RAW12 lanes at 450 Mb/s, 21 standby readbacks, six rejected lane/PLL/timing/rate faults, stream ON/OFF, NACK, arbitration, malformed reads, timeout and wrong ID"
}
imx::exercise_sensor
