# A generator per camera drives two independent AXI4-Lite register windows.
# Channel 1 is Video Demosaic. Channel 2 is the VPSS color converter.
proc camera_isp_commands {} {
    set bayer {0x10 1920 0x18 1080 0x28 0}
    # 12-bit RGB to YCbCr 4:2:2, BT.709 limited range. Signed Q12.
    # Half an 8-bit LSB in the offsets rounds before packing YUYV.
    set matrix {745 2506 253 -411 -1381 1792 1792 -1628 -164 264 2056 2056 256 3840}
    set csc [concat {0 2 1920 1080 0 1919 0 1079} $matrix $matrix]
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

proc camera_isp_generator_config {dir} {
    file mkdir $dir
    set cfg {
        CONFIG.C_ATG_MODE AXI4-Lite CONFIG.C_ATG_SYSINIT_MODES System_Test
        CONFIG.C_ATG_SYSTEM_MAX_CHANNELS 2 CONFIG.C_ATG_MIF_DATA_DEPTH 64
        CONFIG.C_ATG_SYSTEM_CH1_LOW 0x00000000 CONFIG.C_ATG_SYSTEM_CH1_HIGH 0x0000FFFF
        CONFIG.C_ATG_SYSTEM_CH2_LOW 0x00010000 CONFIG.C_ATG_SYSTEM_CH2_HIGH 0x0001FFFF
        CONFIG.C_ATG_SYSTEM_TEST_MAX_CLKS 100000 CONFIG.C_ATG_SYSTEM_CMD_MAX_RETRY 256
    }
    set n 0
    foreach entry [camera_isp_commands] {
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

# The paths in a BD may be relative to the generated IP's source directory.
proc verify_camera_atg {} {
    global out name camera_init_cfg
    foreach label {J31_ISP_Init J26_ISP_Init} {
        set cell [get_bd_cells -hierarchical -filter "NAME == $label"]
        if {[llength $cell] != 1} {error "Expected exactly one $label"}
        set base [file join $out $name.srcs sources_1 bd $name ip ${name}_${label}_0]
        foreach {key expected} $camera_init_cfg {
            set actual [get_property $key $cell]
            if {[string match "*_MIF" $key]} {
                set actual [file normalize [file join $base $actual]]
                if {![file isfile $actual]} {error "Missing generator ROM $actual"}
            }
            if {$actual ne $expected} {error "$label $key expected $expected, got $actual"}
        }
        puts "SCU200_ISP_CHECK $label channels=2 commands=[llength [camera_isp_commands]]"
    }
}
