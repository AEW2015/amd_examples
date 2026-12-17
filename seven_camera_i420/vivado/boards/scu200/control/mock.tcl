# Run in plain tclsh only. Model the open-drain edges seen by the VIO script.
if {[llength [info commands get_hw_vios]]} {error "Run mock.tcl outside Vivado"}
source [file join [file dirname [file normalize [info script]]] start.tcl]
rename after real_after
proc after {milliseconds} {}
proc current_hw_device {} {return mock}
proc get_hw_vios {args} {return {bank j31 j26 dvp}}
proc get_hw_probes {args} {
    set key [lindex $args 1]
    if {[string match *output [lindex $args end]]} {return $key.out}
    if {$key eq "bank"} {return bank.in}
    return [list $key.low $key.high]
}
proc get_property {prop obj} {
    global pins wrong
    lassign [split $obj .] key probe
    switch $prop {
        PART {return xcsu200p}
        CELL_NAME {
            if {$key eq "bank"} {return top/Sensor_Control/mipi_bank_control}
            return top/Sensor_Control/camera_$key
        }
        PROBE_PORT_BITS {return [expr {$probe eq "high" ? "15:8" : "0"}]}
        PROBE_PORT_BIT_COUNT {return [expr {$key eq "bank" ? ($wrong ? 5 : 1) : 8}]}
        INPUT_VALUE {return [format %x [expr {$probe eq "high" ? 0 : $pins($key)}]]}
        default {error "Unknown mock property $prop"}
    }
}
proc set_property {prop val obj} {
    if {$prop eq "OUTPUT_VALUE"} {scan $val %x ::pending}
}
proc refresh_hw_vio {core} {}
array set state {bank 0 j31 0 j26 0 dvp 0}
array set id {j31 0x1a j26 0x10 dvp 0x3c}
array set mem {}
foreach {cam reg value} {j31 0x0016 0x0477 j26 0 0x0219 dvp 0x300a 0x5640} {
    set mem($cam,[expr {$reg+0}]) [expr {$value>>8}]
    set mem($cam,[expr {$reg+1}]) [expr {$value&255}]
}
set active 0
set events {}
proc commit_hw_vio {cam} {
    global pins pending state active pos stage shift reading addr mem events id nack
    set old $state($cam)
    set state($cam) $pending
    if {$cam eq "bank"} {
        set pins(bank) [expr {!$pending}]
        lappend events bank=$pending
        return
    }
    set scl [expr {!($pending & 16)}]
    set sda [expr {!($pending & 32)}]
    if {$scl && !($old & 16) && (($old ^ $pending) & 32)} {
        set active [expr {!$sda}]
        set pos 0
        set stage 0
        set shift 0
        set reading 0
    } elseif {$active && $scl && ($old & 16)} {
        if {$pos < 8} {
            if {$reading} {
                set value [expr {[info exists mem($cam,$addr)] ? $mem($cam,$addr) : 0}]
                set sda [expr {($value >> (7-$pos)) & 1}]
            } else {
                set shift [expr {($shift << 1) | $sda}]
            }
            incr pos
        } else {
            if {$reading} {
                incr addr
            } else {
                set sda $nack
                switch $stage {
                    0 {
                        if {($shift >> 1) != $id($cam)} {error "Wrong I2C address for $cam"}
                        set reading [expr {$shift & 1}]
                    }
                    1 {set addr [expr {$shift << 8}]}
                    2 {incr addr $shift}
                    default {
                        if {$addr == 0x0100} {lappend events $cam=$shift}
                        set mem($cam,$addr) $shift
                        incr addr
                    }
                }
            }
            set shift 0
            set pos 0
            incr stage
        }
    }
    set pins($cam) [expr {$scl | ($sda << 1)}]
}

# The previous five-bit reset probe must be rejected before any writes.
set wrong 1
if {![catch {scu200_camera::start}] || $events ne ""} {error "Stale probes accepted"}
set wrong 0
set nack 0
scu200_camera::start
if {$events ne {bank=0 j31=0 j26=0 j26=1 j26=0 bank=1 j26=1 j31=1}} {
    error "Unexpected startup order $events"
}
if {$state(j31)!=1 || $state(j26)!=1 || $state(dvp)!=9 || $state(bank)!=1 ||
    $mem(j26,343)!=208 || $mem(dvp,12296)!=2 || $mem(dvp,17152)!=63} {
    error "Final control state mismatch"
}
set nack 1
if {![catch {scu200_camera::start} message] || ![string match {*NACK*} $message] || $state(bank)!=0} {
    error "NACK did not hold both receivers in reset"
}
puts "SCU200 MOCK PASS for VIO layout, I2C, SCCB, shared reset, three sensors and NACK"
