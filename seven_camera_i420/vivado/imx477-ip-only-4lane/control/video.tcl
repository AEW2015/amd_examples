# Single-frame register plan, also used by the isolated CSC simulation.
namespace eval imx {
    variable gpio   0x40000000
    variable rx     0x41000000
    variable bayer  0x42000000
    variable color  0x43000000
    variable writer 0x44000000
    variable frame  0xB0000000
}

proc imx::csc_words {} {
    # Q12, BT.709 limited range. Round before conversion from 12 to 8 bits.
    set matrix {745 2506 253 -411 -1381 1792 1792 -1628 -164 264 2056 2056 256 3840}
    return [concat {0 3 2028 1080 0 2027 0 1079} $matrix $matrix]
}

proc imx::checked {base offset value mask} {
    set addr [expr {$base+$offset}]
    wr $addr $value
    set actual [rd $addr]
    if {(($actual ^ $value) & $mask) != 0} {
        error [format "Readback at %08X expected %08X got %08X (mask %08X)" $addr $value $actual $mask]
    }
}

# PG232. Fixed four-lane hardware makes both fields read as 3 (N-1).
# Writing this register would clear lane diagnostics. Read it before touching
# LPDDR5, the sensor or the optional D-PHY registers on the four-lane image.
proc imx::require_four_lanes {} {
    variable rx
    set config [rd [expr {$rx+0x04}]]
    set maximum [expr {1+(($config >> 3) & 3)}]
    set active [expr {1+($config & 3)}]
    if {$config == 0xffffffff || $maximum != 4 || $active != 4} {
        error [format "Expected four fixed CSI-2 lanes, got max=%d active=%d (PCR %08x). Select imx477_ip_only_4lane_wrapper." $maximum $active $config]
    }
    puts [format "J31 CSI-2 max=%d active=%d (PCR %08x)" $maximum $active $config]
}

# PG232 locates the enabled D-PHY register bank at +0x1000. PG202
# DL_STATUS[31:16] is a per-lane high-speed packet counter. It may retain
# its value across reset when no byte clock is present, so sample twice.
proc imx::data_lanes {} {
    variable rx
    set words {}
    foreach offset {0x101c 0x1020 0x1024 0x1028} info {0x40 0x44 0x48 0x4c} {
        lappend words [list [rd [expr {$rx+$offset}]] [rd [expr {$rx+$info}]]]
    }
    return $words
}

proc imx::verify_frame {before status irq} {
    variable rx
    set after [data_lanes]
    set core [rd [expr {$rx+0x10}]]
    set info [rd [expr {$rx+0x60}]]
    set dtype [expr {[rd [expr {$rx+0x64}]] & 0x3f}]
    puts [format "J31 writer=%08x IRQ=%08x CSI=%08x VC0 lines=%d bytes=%d type=%02x" \
        $status $irq $core [expr {$info >> 16}] [expr {$info & 0xffff}] $dtype]
    set silent {}
    set errors {}
    foreach i {0 1 2 3} first $before last $after {
        lassign $first old old_lane
        lassign $last new lane
        set delta [expr {(($new >> 16) - ($old >> 16)) & 0xffff}]
        puts [format "J31 D%d PHY=%08x->%08x packets=%d init=%d stop=%d CSI=%02x->%02x" \
            $i $old $new $delta [expr {($new>>3)&1}] [expr {($new>>6)&1}] $old_lane $lane]
        if {!$delta} {lappend silent D$i}
        # Lane flags can predate the capture. The freshly cleared ISR also
        # detects repeat SoT errors when a lane flag was already set.
        if {$lane & ~$old_lane & 3} {lappend errors D$i}
    }
    # Sampled STOP, current VC0 registers and packet totals vary during
    # shutdown. Do not require matching counts or an instantaneous HS state.
    if {!($status & 2)} {error [format "Frame timeout, writer %08x CSI status %08x IRQ %08x" $status $core $irq]}
    if {$irq & 0x08643f03} {error [format "CSI-2 frame error %08x" $irq]}
    if {[llength $errors]} {error "CSI-2 SoT error on [join $errors {, }]"}
    if {[llength $silent]} {error "No D-PHY packet advance on [join $silent {, }]"}
}

proc imx::configure {} {
    variable rx
    variable bayer
    variable color
    variable writer
    variable frame
    # Disable the CSI controller while configuring the consumers.
    checked $rx 0 0 1
    foreach {off val} {0x10 2028 0x18 1080 0x28 0} {checked $bayer $off $val 0xffff}
    set off 0x10
    foreach word [csc_words] {
        if {$off < 0x50} {
            checked $color $off $word [expr {$off < 0x20 ? 255 : 65535}]
        } else {
            wr [expr {$color+$off}] $word
        }
        incr off 8
    }
    foreach {off val} {0x10 2028 0x18 1080 0x20 2048 0x28 41} {
        checked $writer $off $val 0xffff
    }
    foreach {off offset} {0x30 0 0x3c 0x21c000 0x54 0x2a3000} {
        checked $writer $off [expr {$frame+$offset}] 0xffffffff
    }
    # Discard old status, then arm a single frame from downstream to upstream.
    rd $writer
    set irq [expr {$rx+0x24}]
    wr $irq [rd $irq]
    foreach block [list $writer $color $bayer $rx] {wr $block 1}
}
proc imx::wait_frame {} {
    variable writer
    variable rx
    set deadline [expr {[clock milliseconds]+5000}]
    while {1} {
        set status [rd $writer]
        if {($status & 2) || [clock milliseconds] >= $deadline} {
            # Latch immediately, before JTAG stop requests or lane reads.
            return [list $status [rd [expr {$rx+0x24}]]]
        }
        after 5
    }
}
