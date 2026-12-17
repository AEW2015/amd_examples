# Offline only. Never replace Hardware Manager commands in a live Vivado session.
if {[llength [info commands get_hw_axis]]} {error "Use a separate tclsh for this test"}
source [file join [file dirname [info script]] .. control capture.tcl]
set ram [dict create]
set trace {}
set state standby
set inject none
set writes 0
set prepared 0
set lane_reads {}
set irq_next 0
set flip 0
set burst_count 0
set path [file tempfile file_name]
close $path
set output "${file_name}.i420"
proc check {exprmsg} {
    if {![uplevel 1 [list expr $exprmsg]]} {error "Test failed: $exprmsg"}
}
proc reset_hw_axi {master} {check {$master eq "demo"}}
proc get_property {field obj} {
    global result
    if {$field eq "PART"} {return xcsu200p}
    if {$field eq "DATA"} {return $result}
    error "Unexpected field"
}
proc get_hw_axis {args} {return demo}
proc create_hw_axi_txn {name master args} {
    global pending
    set pending [dict create {*}$args]
    return $name
}
proc delete_hw_axi_txn {op} {unset ::pending}
proc run_hw_axi {op} {
    global pending result ram trace state inject flip burst_count writes lane_reads irq_next
    set a [scan [dict get $pending -address] %llx]
    set n [dict get $pending -len]
    if {$irq_next} {
        check {$a == 0x41000024 && $state eq "streaming"}
        set irq_next 0
    }
    if {[dict get $pending -type] eq "write"} {
        incr writes
        check {$a != 0x41000004}
        set value [scan [dict get $pending -data] %llx]
        if {$a == 0x41000024} {set value 0}
        dict set ram $a $value
        if {($a & 65535) == 0 && $value == 1} {lappend trace [format %08x $a]}
    } elseif {$n == 1} {
        set value 0
        if {[dict exists $ram $a]} {set value [dict get $ram $a]}
        if {$a == 0x40000008} {set value 1}
        if {$a == 0x41000004} {
            set value 0x1b
            switch $inject {
                two {set value 9}
                partial {set value 0x19}
                unmapped {set value 0xffffffff}
            }
        }
        if {$a == 0x44000000 && $state eq "streaming"} {
            set value [expr {$inject eq "timeout" ? 0 : 2}]
            set irq_next 1
        }
        if {$a == 0x41000024 && $state eq "streaming"} {
            set value 0x80000000
            if {$inject eq "crc"} {set value 0x80000200}
            if {$inject eq "fifo"} {set value 0x88000000}
            if {$inject eq "sot_repeat"} {set value 0x80002000}
        }
        # A stale SoT flag alone must not invalidate a later frame.
        if {$a == 0x41000044} {set value 2}
        if {$a == 0x41000048 && $state eq "stopped" && $inject eq "sot"} {set value 1}
        if {$a == 0x41000060} {set value [expr {(1080<<16) + 3042}]}
        if {$a == 0x41000064} {set value 0x2c}
        if {$a >= 0x4100101c && $a <= 0x41001028} {
            check {$state in {standby stopped} && [dict get $ram [expr {0x41000000}]] == 1}
            set i [expr {($a - 0x4100101c)/4}]
            lappend lane_reads $state $i
            # D3 wraps, other counters start nonzero and need not match.
            set count [lindex {20 1000 33 65534} $i]
            if {$state eq "stopped" && $inject ne "idle$i"} {incr count [expr {1080+$i}]}
            set value [expr {(($count & 65535)<<16) | ($i%2 ? 0x48 : 0x09)}]
        }
        set result [format %08x $value]
    } elseif {$n == 2} {
        set vals [list [dict get $ram $a] [dict get $ram [expr {$a+4}]]]
        if {$flip} {set vals [lreverse $vals]}
        set result [format %08x%08x {*}$vals]
    } else {
        check {$n==256 && ($a-0xb0000000) == 1024*$burst_count}
        check {$state eq "stopped"}
        incr burst_count
        set value [expr {$a < 0xb021c000 ? 0x10 : ($a < 0xb02a3000 ? 0x76 : 0xc8)}]
        # Give the first word a pattern and the rest a distinct plane value.
        set data [string repeat [format %02x $value] 1020]
        set result [expr {$flip ? "${data}f0807f01" : "f0807f01${data}"}]
    }
}
# Sensor transactions have a separate mock. Only test the call order here.
proc imx::prepare {} {incr ::prepared; set ::state standby}
proc imx::clock {args} {
    if {$::inject eq "timeout" && $::state eq "streaming"} {return [incr ::virtual_ms 6000]}
    return [::clock {*}$args]
}
proc imx::stream {on} {
    if {$on} {
        check {$::trace eq {44000000 43000000 42000000 41000000}}
        set ::state streaming
        if {$::inject eq "start"} {error "Injected sensor start failure"}
    } else {
        check {!$::irq_next}
        set ::state stopped
        if {$::inject eq "stop"} {error "Injected sensor stop failure"}
    }
}
try {
    foreach inject {two partial unmapped} {
        check {[catch {imx::snapshot dummy $output} err] && [string match {*Expected four fixed*} $err]}
        check {!$writes && !$prepared && ![llength $lane_reads] && ![file exists $output]}
    }
    set inject none
    foreach flip {0 1} {
        set trace {}
        set burst_count 0
        set lane_reads {}
        imx::snapshot dummy $output
        check {$lane_reads eq {standby 0 standby 1 standby 2 standby 3 stopped 0 stopped 1 stopped 2 stopped 3}}
        check {$burst_count == 3240 && [file size $output] == 3285360}
        set f [open $output rb]
        set bytes [read $f]
        close $f
        foreach plane {10 76 c8} start {0 2190240 2737800} width {2028 1014 1014} {
            set pos [expr {$start+$width*2}]
            check {[binary encode hex [string range $bytes $pos [expr {$pos+4}]]] eq "017f80f0$plane"}
            check {[binary encode hex [string index $bytes [expr {$pos-1}]]] eq $plane}
        }
        check {[dict get $ram [expr {0xb0340000}]] == 0}
        check {[dict get $ram [expr {0x4400003c}]] == 0xb021c000}
        check {[dict get $ram [expr {0x44000054}]] == 0xb02a3000}
        check {[dict get $ram [expr {0x43000018}]] == 3}
        check {[dict get $ram [expr {0x42000010}]] == 2028}
        check {[dict get $ram [expr {0x44000028}]] == 41}
        file delete $output
    }
    foreach {inject pattern} {
        crc    {*CSI-2 frame error 80000200*}
        fifo   {*CSI-2 frame error 88000000*}
        sot    {*SoT error on D2*}
        sot_repeat {*CSI-2 frame error 80002000*}
        idle0  {*packet advance on D0*}
        idle1  {*packet advance on D1*}
        idle2  {*packet advance on D2*}
        idle3  {*packet advance on D3*}
        timeout {*Frame timeout*}
        start  {*sensor start failure*}
        stop   {*sensor stop failure*}
    } {
        set trace {}
        set burst_count 0
        set lane_reads {}
        if {![catch {imx::snapshot dummy $output} err] || ![string match $pattern $err]} {
            error "Injection $inject expected $pattern, got '$err'"
        }
        check {!$burst_count && ![file exists $output] && $state eq "stopped"}
        check {[dict get $ram [expr {0x41000000}]] == 0 && $imx::master eq ""}
        if {$inject eq "timeout"} {check {[llength $lane_reads] == 16}}
    }
    puts "READBACK_PASS pre-write four-lane guard, per-lane wrap and stalls, two word orders, 3240 bursts each, Y/U/V, CRC, FIFO, SoT, timeout, cleanup"
} finally {
    file delete $file_name
    if {[file exists $output]} {file delete $output}
}
