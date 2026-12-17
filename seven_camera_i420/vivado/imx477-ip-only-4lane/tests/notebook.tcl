# Run in a fresh tclsh. Never replace commands in a live Vivado session.
if {[llength [info commands get_hw_axis]]} {error "Use a separate tclsh for this test"}
set ::j31_offline 1
set root [file dirname [file dirname [file normalize [info script]]]]
source [file join $root notebook step.tcl]
rename imx::wr {}
rename imx::rd {}
source [file join $root control mock_sensor.tcl]
# The sensor fixture ends by testing an incorrect chip ID.
dict set imx::registers 23 0x77

# Capture only the progress messages sent to the Python notebook.
proc imx::puts {line} {
    if {[string match "*_PROGRESS *" $line]} {lappend ::events $line}
}
proc check_progress {kind total command} {
    global events
    set last 0
    foreach event $events {
        lassign $event tag n count
        imx::assert {$tag eq "${kind}_PROGRESS" && $count == $total && $last < $n && $n <= $total} "Bad progress: $event"
        set last $n
    }
    imx::assert {[llength $events] > 1 && $last == $total} "Incomplete $kind progress"
    imx::assert {[trace info execution $command] eq ""} "Leaked $kind trace"
}

# Instrumentation must not change the register sequence or add I2C reads.
set imx::writes {}
set imx::read_count 0
imx::prepare
set reference $imx::writes
set reads $imx::read_count
set imx::writes {}
set imx::read_count 0
set events {}
imx::with_progress PROFILE sensor_reg 394 prepare
check_progress PROFILE 394 ::imx::sensor_reg
imx::assert {$imx::writes eq $reference && $imx::read_count == $reads} "I2C transactions changed"
set imx::fault nack
set events {}
imx::assert {[catch {imx::with_progress PROFILE sensor_reg 394 prepare} msg] && [string match *NACK* $msg]} "Lost NACK"
imx::assert {$events eq "" && [trace info execution ::imx::sensor_reg] eq ""} "Progress or trace after NACK"

# Make each 1 KiB burst distinct so reordered data is detectable.
proc imx::transfer {addr count} {
    variable frame
    assert {$addr == $frame + 1024*$::burst && $count == 256} "Unexpected burst"
    if {$::burst == $::stop} {error "Read failed"}
    incr ::burst
    return [string repeat [format %08x $::burst] 256]
}
set burst 0
set stop 200
imx::assert {[catch {imx::with_progress DDR transfer 3240 download last_first} msg] && $msg eq "Read failed"} "Lost DDR error"
imx::assert {$imx::completed == 200 && [trace info execution ::imx::transfer] eq ""} "Count or trace after failed burst"
set stop -1
set burst 0
set raw [imx::download last_first]
set burst 0
set events {}
set monitored [imx::with_progress DDR transfer 3240 download last_first]
check_progress DDR 3240 ::imx::transfer
imx::assert {$burst == 3240 && [string length $monitored] == 3285360 && $monitored eq $raw} "DDR readback changed"
puts "PASS notebook progress, 394 profile writes, 3240 DDR bursts, identical I420, NACK and read error cleanup"

# Resolve a single adapter or an exact cable ID, never a wildcard.
proc get_hw_targets {args} {return $::targets}
proc get_property {property target} {
    if {$property eq "NAME"} {return "host/xilinx_tcf/Xilinx/$target"}
    if {$property eq {REGISTER.JTAG_STATUS.BIT[34]_DONE}} {return $::done}
    error "Unexpected property $property"
}
set targets {board1}
imx::assert {[select_target auto] eq "board1"} "Single cable selection failed"
set targets {board1 board2}
imx::assert {[catch {select_target auto}] && [catch {select_target board*}]} "Ambiguous cable selection"
imx::assert {[select_target board2] eq "board2"} "Wrong cable selected"
puts "PASS exact JTAG target selection and ambiguous target rejection"

# Exercise the programming path with fake Hardware Manager commands.
set probes [info script]
set programmed 0
set closed 0
foreach cmd {open_hw_manager connect_hw_server current_hw_device refresh_hw_device} {
    proc $cmd args {}
}
proc open_hw_target {target} {imx::assert {$target eq "board2"} "Unexpected board"}
proc set_property {property value target} {dict set ::settings $property $value}
proc get_hw_devices {args} {return xcsu200p_0}
proc program_hw_devices {device} {
    imx::assert {$device eq "xcsu200p_0"} "Wrong device"
    imx::assert {[file tail [dict get $::settings PROGRAM.FILE]] eq "j31.pdi"} "Wrong image"
    imx::assert {[dict get $::settings PROBES.FILE] eq $::probes} "Wrong probes"
    incr ::programmed
}
proc get_hw_axis {args} {return axi_0}
proc close_hw_manager {} {incr ::closed}
set done 1
run_stage program board2 {}
set done 0
imx::assert {[catch {run_stage program board2 {}} msg] && $msg eq "FPGA DONE is low"} "Missed failed load"
imx::assert {$programmed == 2 && $closed == 2} "Hardware Manager cleanup failed"
puts "PASS simulated volatile load, DONE failure and Hardware Manager cleanup"
