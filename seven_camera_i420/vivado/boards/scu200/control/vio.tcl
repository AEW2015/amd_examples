# Adapter for the four VIOs under Sensor_Control on the selected SCU200.
namespace eval scu200_camera {
    variable address
    array set address {j31 0x1a j26 0x10 dvp 0x3c}
}

proc scu200_camera::bind_vios {} {
    variable core; variable inputs; variable out
    set device [current_hw_device]
    if {[llength $device] != 1 || ![string match -nocase xcsu200p* [get_property PART $device]]} {
        error "Select the programmed SCU200 and load its matching probes file"
    }
    set vios [get_hw_vios -quiet -of_objects $device]
    foreach key {bank j31 j26 dvp} cell {mipi_bank_control camera_j31 camera_j26 camera_dvp} {
        set matches {}
        foreach v $vios {
            if {[string match "*/Sensor_Control/$cell" /[get_property CELL_NAME $v]]} {
                lappend matches $v
            }
        }
        if {[llength $matches] != 1} {error "Expected one Sensor_Control/$cell VIO"}
        set core($key) [lindex $matches 0]
        set output [get_hw_probes -of_objects $core($key) -filter {TYPE == vio_output}]
        set outWidth [expr {$key eq "bank" ? 1 : 8}]
        set inWidth [expr {$key eq "bank" ? 1 : 16}]
        if {[llength $output] != 1 || [get_property PROBE_PORT_BIT_COUNT $output] != $outWidth} {
            error "$cell needs a single $outWidth-bit output"
        }
        set out($key) [lindex $output 0]
        set_property OUTPUT_VALUE_RADIX HEX $out($key)
        set mask 0
        set inputs($key) {}
        foreach probe [get_hw_probes -of_objects $core($key) -filter {TYPE == vio_input}] {
            set bits [get_property PROBE_PORT_BITS $probe]
            set count [get_property PROBE_PORT_BIT_COUNT $probe]
            if {[regexp {^([0-9]+):([0-9]+)$} $bits -> a b]} {
                if {abs($a-$b)+1 != $count} {error "Bad input range on $cell"}
                set bits [expr {min($a,$b)}]
            }
            if {![string is integer -strict $bits] || $bits < 0 || $count < 1 || $bits+$count > $inWidth} {
                error "Unexpected VIO input layout on $cell"
            }
            set part [expr {((1 << $count)-1) << $bits}]
            if {$part & $mask} {error "Overlapping input bits on $cell"}
            set mask [expr {$mask | $part}]
            set_property INPUT_VALUE_RADIX HEX $probe
            lappend inputs($key) [list $probe $bits]
        }
        if {$mask != (1 << $inWidth)-1} {error "Incomplete input probes on $cell"}
    }
}

proc scu200_camera::sample {key} {
    variable core; variable inputs
    refresh_hw_vio $core($key)
    set pins 0
    foreach piece $inputs($key) {
        lassign $piece probe offset
        set raw [get_property INPUT_VALUE $probe]
        if {![regexp -nocase {^(?:0x)?[a-f0-9]+$} $raw]} {error "Unreadable $key VIO"}
        scan $raw %x value
        set pins [expr {$pins | ($value << $offset)}]
    }
    return $pins
}

proc scu200_camera::drive {key value} {
    variable core; variable out; variable shadow
    set_property OUTPUT_VALUE [format %X $value] $out($key)
    commit_hw_vio $core($key)
    set shadow($key) $value
}

# SCL and SDA are open drain. Output bits 4 and 5 pull them low.
proc scu200_camera::line {bit low} {
    variable cam; variable shadow
    drive $cam [expr {($shadow($cam) & ~(1 << $bit)) | ($low << $bit)}]
}

proc scu200_camera::raise_clock {} {
    variable cam
    line 4 0
    for {set n 0} {$n < 20} {incr n} {
        set pins [sample $cam]
        if {$pins & 1} {return [expr {($pins >> 1) & 1}]}
        after 5
    }
    error "$cam SCL did not rise"
}

proc scu200_camera::start_bus {} {
    line 5 0
    if {![raise_clock]} {error "SDA held low before START"}
    line 5 1
    line 4 1
}

proc scu200_camera::stop_bus {} {
    line 4 1
    line 5 1
    try {raise_clock} finally {line 5 0}
}

proc scu200_camera::send {value} {
    variable cam
    for {set i 7} {$i >= 0} {incr i -1} {
        line 5 [expr {!(($value >> $i) & 1)}]
        raise_clock
        line 4 1
    }
    line 5 0
    set nack [raise_clock]
    line 4 1
    if {$nack} {error [format "%s NACK on 0x%02x" $cam $value]}
}

proc scu200_camera::receive {ack} {
    line 5 0
    set value 0
    for {set i 0} {$i < 8} {incr i} {
        set value [expr {($value << 1) | [raise_clock]}]
        line 4 1
    }
    line 5 $ack
    raise_clock
    line 4 1
    line 5 0
    return $value
}

proc scu200_camera::register {reg args} {
    variable address; variable cam
    try {
        start_bus
        send [expr {$address($cam) << 1}]
        send [expr {$reg >> 8}]
        send [expr {$reg & 255}]
        if {[llength $args]} {
            foreach byte $args {send $byte}
        } else {
            start_bus
            send [expr {($address($cam) << 1) | 1}]
            set high [receive 1]
            return [expr {($high << 8) | [receive 0]}]
        }
    } finally {stop_bus}
}
