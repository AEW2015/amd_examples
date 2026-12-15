# Exercise every recipe with an offline recorder. No Vivado commands run here.
set here [file dirname [info script]]
source [file join $here designs.tcl]
set fd [open [file join $here build.tcl] r]
if {![info complete [read $fd]]} {error "Incomplete Tcl in build.tcl"}
close $fd

proc expect {ok message} {if {!$ok} {error $message}}
proc core {name type values} {
    global cells
    expect [expr {![dict exists $cells $name]}] "Duplicate cell $name"
    dict set cells $name [list $type [dict create {*}$values]]
}
proc endpoint {path} {
    global cells seen
    lassign [split $path /] cell pin
    expect [expr {$pin ne "" && [dict exists $cells $cell]}] "Missing cell for $path"
    expect [expr {![dict exists $seen $path]}] "Double connection on $path"
    dict set seen $path 1
}
proc boundary {path name} {
    global ports
    endpoint $path
    expect [expr {![dict exists $ports $name]}] "Duplicate port $name"
    dict set ports $name $path
}
proc input_exists {path} {return 1}
proc signal_port {path name} {boundary $path $name}
proc fixed {path width value} {endpoint $path}
proc stream {path name bytes hz} {
    boundary $path $name
    dict set ::streams $name [list $bytes $hz]
}
proc control {path name} {boundary $path $name}
proc interface_link {a b} {endpoint $a; endpoint $b; dict set ::links $a $b}
proc memory_port {path name base size} {
    boundary $path $name
    expect [expr {$base == 0xB0000000 && $size eq "32M"}] "Wrong frame window"
}
proc domain {name hz pins rst resets buses} {
    foreach p [concat $pins $resets] {endpoint $p}
    dict set ::clocks $name $hz
}
proc dma_streams {cell} {endpoint $cell/S_AXIS_C2H_0; endpoint $cell/M_AXIS_H2C_0}
proc check_diagram {name cfg} {
    global cells ports seen links clocks streams
    foreach table {cells ports seen links clocks streams} {set $table {}}
    draw $name $cfg
    set expected [dict get {quad_video 8 packet_tx 2 local_video 5 planar_video 3 pcie_stream 1} $name]
    if {$name eq "local_video"} {
        foreach n {sensor0 sensor1} {
            if {[dict exists $cfg $n]} {incr expected}
        }
        expect [expr {[dict get $streams YUYV_IN] eq "4 100000000"}] "Expected YUYV input"
    }
    expect [expr {[dict size $cells] == $expected}] "Unexpected core count in $name"
    if {$name eq "packet_tx"} {
        expect [expr {[dict get $links packets/M_AXIS] eq "bytes_out/S_AXIS" &&
            [dict get $clocks tx_clk] == 125000000 &&
            [dict get $streams PACKET_IN] eq "8 100000000"}] "Packet path mismatch"
    }
    if {$name eq "planar_video"} {
        expect [expr {[dict get $streams VIDEO_IN] eq "6 100000000" &&
            [dict get $links convert/m_axis] eq "writer/s_axis_video"}] "Writer path mismatch"
    }
    puts "RECIPE_PASS $name"
}
set cfg [load_settings]
dict for {role names} $projects {
    foreach name $names {check_diagram $name $cfg}
}
# Synthetic, nonphysical strings exercise the optional configuration branches.
set sample [camera_settings {sensor0 {0 TEST0 TEST1 TEST2} sensor1 {1 TEST3 TEST4 TEST5} pcie_quad TEST}]
check_diagram local_video $sample
check_diagram pcie_stream $sample
foreach bad {{unknown 0} {sensor0 {0 TEST0 TEST0 TEST1}} {pcie_quad {bad value}}} {
    expect [catch {camera_settings $bad}] "Expected invalid setting to fail"
}
puts "OFFLINE_PASS recipes only"
