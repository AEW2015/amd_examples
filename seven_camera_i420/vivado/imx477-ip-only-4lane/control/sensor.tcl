# SCU200 J31 IMX477. Source after defining imx::rd address and imx::wr address value.
# No hardware operations run when this file is sourced.
namespace eval imx {
    variable sensor_dir [file dirname [file normalize [info script]]]
    variable sensor_gpio 0x40000000
    variable sensor_iic 0x40800000
}

# AMD PG090 AXI IIC v2.1 dynamic controller. Requests fit entirely in the TX FIFO.
proc imx::iic_init {} {
    variable sensor_iic
    wr [expr {$sensor_iic+0x40}] 0x0a
    wr [expr {$sensor_iic+0x120}] 15
    wr [expr {$sensor_iic+0x100}] 2
    wr [expr {$sensor_iic+0x100}] 1
    set sr [rd [expr {$sensor_iic+0x104}]]
    if {($sr & 0xff) != 0xc0} {
        error [format "J31 AXI IIC did not initialize, status 0x%02x" $sr]
    }
}

# Without a payload read two consecutive bytes. With a payload write 1 to 4 bytes.
proc imx::sensor_reg {reg args} {
    variable sensor_iic
    set cr [expr {$sensor_iic+0x100}]
    set sr [expr {$sensor_iic+0x104}]
    set tx [expr {$sensor_iic+0x108}]
    set rx [expr {$sensor_iic+0x10c}]
    set isr [expr {$sensor_iic+0x20}]
    set label [format "IMX477 0x%04x" $reg]
    if {$reg < 0 || $reg > 65535 || [llength $args] > 4} {error "Invalid transfer for $label"}
    set reading [expr {![llength $args]}]
    # Address 0x1a, 16-bit register MSB first, bit 8 START, bit 9 STOP.
    set fifo [list 0x134 [expr {$reg >> 8}] [expr {$reg & 255}]]
    if {$reading} {
        # Repeated START with read direction and a two-byte read count.
        lappend fifo 0x135 0x202
    } else {
        foreach byte $args {
            if {$byte < 0 || $byte > 255} {error "Invalid payload for $label"}
            lappend fifo $byte
        }
        lset fifo end [expr {0x200 | [lindex $fifo end]}]
    }
    # A dynamic read may leave an unused word in TX. Clear it before reuse.
    wr $cr 3
    wr $cr 1
    set stale [expr {[rd $isr] & 3}]
    if {$stale} {wr $isr $stale}
    foreach word $fifo {wr $tx $word}
    for {set retry 0} {$retry < 100} {incr retry} {
        set status [rd $sr]
        set event [rd $isr]
        if {$event & 1} {error "$label lost arbitration"}
        if {!$reading && ($event & 2)} {error "$label write NACK"}
        if {!($status & 4)} {
            if {!$reading && ($status & 0x80)} {return}
            if {$reading && !($status & 0x40)} {
                # A final NACK is normal for a read. Require both data bytes.
                set hi [expr {[rd $rx] & 255}]
                if {[rd $sr] & 0x40} {error "$label short read"}
                set lo [expr {[rd $rx] & 255}]
                if {!([rd $sr] & 0x40)} {error "$label excess data"}
                return [expr {($hi << 8) | $lo}]
            }
            if {$reading && ($event & 2)} {error "$label address NACK"}
        }
        after 1
    }
    error [format "%s timeout, status 0x%02x IRQ 0x%02x" $label $status $event]
}

proc imx::sensor_check {reg expected {byte 0}} {
    set value [sensor_reg $reg]
    if {$byte} {set value [expr {$value >> 8}]}
    if {$value != $expected} {
        error [format "IMX477 0x%04x expected 0x%04x, received 0x%04x" $reg $expected $value]
    }
}

proc imx::sensor_table {name} {
    variable sensor_dir
    set file [open [file join $sensor_dir $name] r]
    set rows {}
    try {
        while {[gets $file line] >= 0} {
            if {$line eq "" || [string match "#*" $line]} {continue}
            if {![regexp {^[0-9a-fA-F]{4} [0-9a-fA-F]{2}$} $line]} {error "Invalid row in $name"}
            scan $line {%x %x} reg byte
            if {$reg == 0x0100} {error "Do not change stream state from $name"}
            lappend rows $reg $byte
        }
    } finally {close $file}
    if {![llength $rows]} {error "Empty table $name"}
    return $rows
}

proc imx::prepare {} {
    variable sensor_gpio
    set rows [concat [sensor_table common.regs] [sensor_table 2028x1080.regs]]
    # Fixed-output GPIO, bit 0 PWR_EN high, bit 1 LED_EN_XCLK low.
    wr $sensor_gpio 1
    after 100
    iic_init
    sensor_check 0x0016 0x0477
    sensor_reg 0x0100 0
    sensor_check 0x0100 0 1
    foreach {reg val} $rows {sensor_reg $reg $val}
    # Four-lane J31 profile derived from the Kurokesu IMX477 driver.
    # https://github.com/Kurokesu/imx477-rpi-driver/blob/f7a1bd34ffc1461362c393fc3582197efbed7daa/imx477.c#L1577-L1600
    # 24 MHz / 2 (0x030d) * 150 / 4 (0x030b) gives 450 Mb/s per lane.
    # 0x0820 stores the aggregate 4 * 450 Mb/s in unsigned 16.16 format.
    sensor_reg 0x030e 0 150
    sensor_reg 0x0820 7 8 0 0
    sensor_reg 0x0112 12 12
    sensor_reg 0x0309 12
    sensor_reg 0x3f0d 1
    sensor_reg 0x0342 0x2e 0xe0
    sensor_reg 0x0340 0x09 0x1e
    sensor_reg 0x0202 0x07 0xd0
    sensor_reg 0x0204 0x03 0xa0
    sensor_reg 0x020e 0x01 0
    # Reject a two-lane or incorrectly clocked sensor before enabling capture.
    foreach {reg expected} {
        0x0114 3 0x030b 4 0x030d 2 0x0808 0 0x0309 12 0x3f0d 1
    } {sensor_check $reg $expected 1}
    foreach {reg expected} {
        0x0136 0x1800 0x030e 150 0x0820 1800 0x0822 0
        0x034c 2028 0x034e 1080 0x0112 0x0c0c 0x0342 12000 0x0340 2334
        0x0202 2000 0x0204 928 0x020e 256
    } {sensor_check $reg $expected}
    sensor_check 0x0100 0 1
    puts "J31 IMX477 ready in standby, RAW12 2028x1080, four lanes at 450 Mb/s each"
}

proc imx::stream {enabled} {
    if {![string is boolean -strict $enabled]} {error "Use imx::stream 0 or imx::stream 1"}
    set value [expr {!!$enabled}]
    sensor_reg 0x0100 $value
    sensor_check 0x0100 $value 1
}
