# A generator per camera drives two independent AXI4-Lite register windows.
# Channel 1 is Video Demosaic. Channel 2 is the VPSS color converter.
proc isp_commands {} {
    set bayer {0x10 1296 0x18 972 0x28 3}
    set matrix {748 2516 254 -412 -1387 1799 1799 -1634 -165 256 2048 2048 256 3840}
    set csc [concat {0 1 1296 972 0 1295 0 971} $matrix $matrix]
    set commands {}
    foreach {offset value} $bayer {
        lappend commands [list W $offset $value 0xffffffff]
    }
    set address 0x10010
    foreach value $csc {
        lappend commands [list W $address $value 0xffffffff]
        incr address 8
    }
    # Check phase and both geometries before enabling the two video stages.
    foreach {offset value} $bayer {
        lappend commands [list R $offset $value 0xffff]
    }
    set address 0x10010
    foreach value [lrange $csc 0 7] {
        lappend commands [list R $address $value [expr {$address < 0x10020 ? 0xff : 0xffff}]]
        incr address 8
    }
    # Start downstream first. The start bit can clear, auto-restart must persist.
    foreach reg {0x10000 0x00000} {
        lappend commands [list W $reg 0x81 0xffffffff] [list R $reg 0x80 0x80]
    }
    return $commands
}

proc isp_generator_config {dir} {
    file mkdir $dir
    set cfg {
        CONFIG.C_ATG_MODE AXI4-Lite CONFIG.C_ATG_SYSINIT_MODES System_Test
        CONFIG.C_ATG_SYSTEM_MAX_CHANNELS 2 CONFIG.C_ATG_MIF_DATA_DEPTH 64
        CONFIG.C_ATG_SYSTEM_CH1_LOW 0x00000000 CONFIG.C_ATG_SYSTEM_CH1_HIGH 0x0000FFFF
        CONFIG.C_ATG_SYSTEM_CH2_LOW 0x00010000 CONFIG.C_ATG_SYSTEM_CH2_HIGH 0x0001FFFF
        CONFIG.C_ATG_SYSTEM_TEST_MAX_CLKS 100000 CONFIG.C_ATG_SYSTEM_CMD_MAX_RETRY 256
    }
    set n 0
    foreach entry [isp_commands] {
        lassign $entry mode address data mask
        incr n
        # Bit 17 records failures, bit 16 selects write. Success advances
        # to n, failure jumps to the final empty command at address 63.
        set ctrl [expr {0x20000 | (($mode eq "W") << 16) | ($n << 8) | 63}]
        foreach {column value} [list addr $address data $data mask $mask ctrl $ctrl] {
            lappend rom($column) [format %08x [expr {$value & 0xffffffff}]]
        }
    }
    if {$n > 63} {error "AXI traffic program exceeds the 64-word ROM"}
    foreach column {addr data mask ctrl} {
        while {[llength $rom($column)] < 64} {
            lappend rom($column) [expr {$column eq "addr" ? "ffffffff" : "00000000"}]
        }
        set path [file join $dir isp_${column}.coe]
        set file [open $path w]
        puts $file "memory_initialization_radix=16;"
        puts $file "memory_initialization_vector="
        puts $file "[join $rom($column) ,\n];"
        close $file
        lappend cfg CONFIG.C_ATG_SYSTEM_INIT_[string toupper $column]_MIF $path
    }
    return $cfg
}
