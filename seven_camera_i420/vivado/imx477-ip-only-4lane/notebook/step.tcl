# Run one J31 notebook step inside Vivado. Uses only the existing JTAG AXI master.
set base [file dirname [file dirname [file normalize [info script]]]]
set probes [file join $base build j31.ltx]
source [file join $base control capture.tcl]

# Observe completed operations without issuing extra transactions. The trace
# runs only during standby setup or after streaming has stopped.
proc imx::progress_tick {kind total call code result op} {
    variable completed
    if {$code != 0 || $completed >= $total} {return}
    # The two register tables contain only one-byte writes and exclude 0x0100.
    if {$kind eq "PROFILE" && ([llength $call] != 3 || [lindex $call 1] == 0x0100)} {return}
    incr completed
    if {$completed == $total || $completed % (($total+19)/20) == 0} {
        puts "${kind}_PROGRESS $completed $total"
        flush stdout
    }
}
proc imx::with_progress {kind operation total args} {
    variable completed 0
    set callback [list ::imx::progress_tick $kind $total]
    trace add execution $operation leave $callback
    try {
        {*}$args
    } finally {
        trace remove execution $operation leave $callback
    }
}

# Reuse the normal CSC program for both banks, scaling each RGB column before
# the FPGA writes I420. Offsets are expressed in the 12-bit output domain.
rename imx::csc_words imx::nominal_csc
namespace eval imx {variable correction {}}
proc imx::csc_words {} {
    variable correction
    set words [nominal_csc]
    if {![llength $correction]} {return $words}
    foreach first {8 22} {
        for {set i 0} {$i < 9} {incr i} {
            set index [expr {$first + $i}]
            set gain [lindex $correction [expr {$i%3}]]
            set k [expr {round([lindex $words $index]*$gain/256.0)}]
            lset words $index $k
        }
        for {set c 0} {$c < 3} {incr c} {
            lset words [expr {$first+9+$c}] [lindex $correction [expr {3+$c}]]
        }
    }
    return $words
}

proc imx::identify {} {
    variable sensor_gpio
    wr $sensor_gpio 1
    after 100
    iic_init
    set ident [sensor_reg 0x0016]
    puts [format "CAMERA address=0x1A register=0x0016 id=0x%04X" $ident]
    if {$ident != 0x0477} {error "J31 did not identify as an IMX477"}
}
proc imx::set16 {reg value} {
    sensor_reg $reg [expr {($value>>8)&255}] [expr {$value&255}]
    sensor_check $reg $value
}
proc imx::check_profile {} {
    sensor_check 0x0100 0 1
    sensor_check 0x0114 3 1
    foreach {reg expected} {0x0112 0x0c0c 0x034c 2028 0x034e 1080 0x0342 12000 0x0340 2334 0x0820 1800} {
        sensor_check $reg $expected
    }
}
proc imx::memory_ready {} {
    variable gpio
    set deadline [expr {[clock milliseconds]+5000}]
    while {!([rd [expr {$gpio+8}]] & 1)} {
        if {[clock milliseconds] > $deadline} {error "LPDDR5 did not calibrate"}
        after 20
    }
    set order [burst_order]
    puts "DDR calibrated=1 scratch=passed order=$order"
    return $order
}

# Mark the first and last full active word on each plane. Stride padding is
# excluded. The writer must replace every marker before we accept the frame.
proc imx::markers {action} {
    variable frame
    foreach {offset rows stride active} {0 1080 2048 2028 0x21c000 540 1024 1014 0x2a3000 540 1024 1014} {
        set start [expr {$frame+$offset}]
        set last [expr {$start+($rows-1)*$stride+($active/4-1)*4}]
        foreach address [list $start $last] {
            if {$action eq "set"} {wr $address 0xff00ff00}
            if {([rd $address]==0xff00ff00) != ($action eq "set")} {
                error [format "DDR freshness test failed at %08x during %s" $address $action]
            }
        }
    }
}
proc imx::one_shot {stage dest settings} {
    variable correction
    variable rx
    variable writer
    variable bayer
    variable color
    if {[file exists $dest]} {error "Refusing to overwrite $dest"}
    set order [memory_ready]
    identify
    check_profile
    set correction {}
    set exposure 2000
    set analog 928
    if {$stage eq "calibrated"} {
        if {[llength $settings]!=8} {error "Expected exposure, analog, three gains and three offsets"}
        foreach n $settings lo {4 0 128 128 128 0 0 0} hi {2312 978 768 768 768 4095 4095 4095} {
            if {![string is integer -strict $n] || $n<$lo || $n>$hi} {error "Out of range camera setting $n"}
        }
        lassign $settings exposure analog
        set correction [lrange $settings 2 end]
    } elseif {[llength $settings] || $stage ni {bars normal}} {error "Invalid stage or settings"}
    set pattern [expr {$stage eq "bars" ? 2 : 0}]
    set16 0x0600 $pattern
    set16 0x0202 $exposure
    set16 0x0204 $analog
    set16 0x020e 256
    puts "SETTINGS pattern=$pattern exposure=$exposure analog=$analog digital=256"
    puts "CSC [lrange [csc_words] 8 21]"
    wr $rx 0
    after 20
    foreach block [list $bayer $color $writer] {
        set ctrl [rd $block]
        if {($ctrl & 0x81) || !($ctrl & 4)} {
            error [format "Video block %08x is busy (%08x). Restart from step 1." $block $ctrl]
        }
    }
    markers set
    # The one-shot writer stops accepting video after one frame. At 30 Hz
    # JTAG can miss the stop window, causing an extra frame and CSI SLBF.
    # Give the stop transaction 200 ms between frame starts. Keep line
    # length, integration time and D-PHY rate unchanged. Restore VTS in standby.
    set16 0x0340 14000
    try {
        configure
        set before [data_lanes]
        if {[rd $writer] & 2} {error "Writer completed before streaming. Restart from step 1."}
        try {
            stream 1
            lassign [wait_frame] status irq
        } finally {
            stream 0
            after 220
        }
        verify_frame $before $status $irq
        if {!($irq & 0x80000000)} {error "No fresh CSI frame received interrupt"}
    } finally {
        wr $rx 0
        sensor_check 0x0100 0 1
        set16 0x0340 2334
    }
    puts "STILL frame_lines=14000 restored=2334"
    markers check
    puts "DDR overwritten=6"
    # Two 1 KiB bursts per Y row and one per U or V row, including padding.
    set image [with_progress DDR transfer [expr {2*1080 + 2*540}] download $order]
    set f [open $dest {WRONLY CREAT EXCL}]
    try {
        fconfigure $f -translation binary -encoding binary
        puts -nonewline $f $image
    } finally {close $f}
    if {[file size $dest] != 3285360} {error "Invalid frame length"}
    puts "FRAME $stage bytes=3285360"
}

proc select_target {cable} {
    set matches {}
    set names {}
    foreach target [get_hw_targets -quiet] {
        set serial [file tail [get_property NAME $target]]
        lappend names $serial
        if {$cable eq "auto" || $cable eq $serial} {lappend matches $target}
    }
    if {[llength $matches] != 1} {
        error "Expected one matching target. Set CABLE in step 1. Available cable IDs: $names"
    }
    return [lindex $matches 0]
}

proc run_stage {stage cable settings} {
    global base probes
    if {$stage ni {program identify configure bars normal calibrated}} {error "Unknown stage"}
    if {$stage ne "calibrated" && [llength $settings]} {error "Unexpected camera settings"}
    if {![file isfile $probes]} {error "Missing $probes. Run implement.tcl first."}
    open_hw_manager
    try {
        connect_hw_server -url TCP:127.0.0.1:3121
        set target [select_target $cable]
        puts "J31_TARGET [file tail [get_property NAME $target]]"
        set_property PARAM.FREQUENCY 10000000 $target
        open_hw_target $target
        set device [get_hw_devices -quiet xcsu200p*]
        if {[llength $device]!=1} {error "Expected one SCU200 FPGA"}
        current_hw_device $device
        if {$stage eq "program"} {
            set_property PROGRAM.FILE [file join $base build j31.pdi] $device
        }
        set_property PROBES.FILE $probes $device
        if {$stage eq "program"} {
            puts "Programming J31 over JTAG"
            flush stdout
            program_hw_devices $device
        }
        refresh_hw_device $device
        if {[get_property {REGISTER.JTAG_STATUS.BIT[34]_DONE} $device] ne "1"} {error "FPGA DONE is low"}
        set axes [get_hw_axis -of_objects $device]
        if {[llength $axes]!=1} {error "Expected one JTAG AXI master. Run step 1."}
        if {$stage eq "program"} {
            puts "SCU200 DONE=1"
            puts "STAGE_OK program"
            return
        }
        set imx::master [lindex $axes 0]
        reset_hw_axi $imx::master
        imx::require_four_lanes
        switch $stage {
            identify {imx::identify}
            configure {
                set rows [expr {([llength [imx::sensor_table common.regs]] +
                                 [llength [imx::sensor_table 2028x1080.regs]]) / 2}]
                imx::with_progress PROFILE sensor_reg $rows prepare
                imx::set16 0x0600 0
                imx::check_profile
                puts "PROFILE RAW12 2028x1080 lanes=4 lane_Mbps=450 standby=1"
            }
            default {imx::one_shot $stage [file join [pwd] $stage.i420] $settings}
        }
        puts "STAGE_OK $stage"
    } finally {
        set imx::master ""
        close_hw_manager
    }
}
if {![info exists ::j31_offline]} {
    run_stage [lindex $argv 0] [lindex $argv 1] [lrange $argv 2 end]
}
