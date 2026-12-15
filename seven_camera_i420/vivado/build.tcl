# Run with the companion launcher in a fresh output directory.
source [file join [file dirname [info script]] designs.tcl]
if {[llength $argv] != 3} {error "Expected capture|host PART PROJECT_DIR"}
lassign $argv role part output
set diagrams [dict get $projects $role]
set output [file normalize $output]
if {[file exists $output]} {error "Project directory already exists"}
set cfg [load_settings]

proc core {name type settings} {
    set def xilinx.com:ip:$type
    if {![llength [get_ipdefs -all -quiet $def]]} {error "Missing IP $def for this part"}
    set args {}
    foreach {key val} $settings {lappend args CONFIG.$key $val}
    set cell [create_bd_cell -type ip -vlnv $def -set_param $args $name]
    foreach {key expected} $args {
        set actual [get_property $key $cell]
        if {![string equal -nocase $expected $actual] && $expected != $actual} {
            error "$name changed $key. Inspect the IP configuration."
        }
    }
}

proc fixed {path width value} {
    set instance [string map {/ _} $path]_tie
    core $instance xlconstant:1.1 [list CONST_WIDTH $width CONST_VAL $value]
    connect_bd_net [get_bd_pins $instance/dout] [get_bd_pins $path]
}

proc input_exists {path} {
    set p [get_bd_pins -quiet $path]
    return [expr {[llength $p] && [get_property DIR $p] eq "I"}]
}

proc signal_port {path name} {
    set p [get_bd_pins $path]
    set options [list -dir [get_property DIR $p]]
    if {[get_property LEFT $p] ne ""} {
        lappend options -from [get_property LEFT $p] -to [get_property RIGHT $p]
    }
    connect_bd_net $p [create_bd_port {*}$options $name]
}

proc domain {name hz pins rst resets buses} {
    set clk [create_bd_port -dir I -type clk -freq_hz $hz $name]
    connect_bd_net $clk [get_bd_pins $pins]
    if {$rst ne ""} {
        set r [create_bd_port -dir I -type rst $rst]
        set_property CONFIG.POLARITY ACTIVE_LOW $r
        connect_bd_net $r [get_bd_pins $resets]
        set_property CONFIG.ASSOCIATED_RESET $rst $clk
    }
    if {$buses eq "auto"} {
        set buses {}
        foreach p [get_bd_intf_ports] {
            if {[string match "*:ax*rtl:*" [get_property VLNV $p]]} {
                lappend buses [get_property NAME $p]
            }
        }
    }
    if {[llength $buses]} {set_property CONFIG.ASSOCIATED_BUSIF [join $buses :] $clk}
}

proc interface_link {a b} {
    connect_bd_intf_net [get_bd_intf_pins $a] [get_bd_intf_pins $b]
}

proc boundary {path name {settings {}}} {
    set p [get_bd_intf_pins $path]
    set port [create_bd_intf_port -mode [get_property MODE $p] -vlnv [get_property VLNV $p] $name]
    if {[llength $settings]} {set_property -dict $settings $port}
    connect_bd_intf_net $p $port
}

proc stream {path name bytes hz} {
    set params [list CONFIG.FREQ_HZ $hz]
    if {$bytes} {
        set p [get_bd_intf_pins $path]
        lappend params CONFIG.TDATA_NUM_BYTES $bytes
        foreach key {HAS_TREADY HAS_TKEEP HAS_TSTRB HAS_TLAST TDEST_WIDTH TID_WIDTH TUSER_WIDTH} {
            set v [get_property CONFIG.$key $p]
            if {$v ne ""} {lappend params CONFIG.$key $v}
        }
    }
    boundary $path $name $params
}

proc control {path name} {
    boundary $path $name {CONFIG.PROTOCOL AXI4LITE CONFIG.ADDR_WIDTH 32
        CONFIG.DATA_WIDTH 32 CONFIG.FREQ_HZ 100000000}
    set segments [get_bd_addr_segs -of_objects [get_bd_intf_pins $path]]
    if {![llength $segments]} {error "No register map for $path"}
    foreach segment $segments {
        assign_bd_address -target_address_space [get_bd_addr_spaces $name] $segment
    }
}

proc memory_port {path name base size} {
    set p [get_bd_intf_pins $path]
    boundary $path $name [list CONFIG.FREQ_HZ 100000000 CONFIG.PROTOCOL AXI4 \
        CONFIG.ADDR_WIDTH [get_property CONFIG.ADDR_WIDTH $p] \
        CONFIG.DATA_WIDTH [get_property CONFIG.DATA_WIDTH $p]]
    assign_bd_address -offset $base -range $size \
        -target_address_space [get_bd_addr_spaces writer/Data_m_axi_mm_video] \
        [get_bd_addr_segs $name/Reg]
}

proc dma_streams {cell} {
    set pin [get_bd_pins $cell/axi_aclk]
    set hz [get_property CONFIG.FREQ_HZ $pin]
    set input $cell/S_AXIS_C2H_0
    stream $input TO_HOST [get_property CONFIG.TDATA_NUM_BYTES [get_bd_intf_pins $input]] $hz
    stream $cell/M_AXIS_H2C_0 FROM_HOST 0 $hz
    set clk [create_bd_port -type clk -dir O stream_clk]
    set rst [create_bd_port -type rst -dir O stream_resetn]
    set_property -dict [list CONFIG.FREQ_HZ $hz CONFIG.ASSOCIATED_BUSIF TO_HOST:FROM_HOST \
        CONFIG.ASSOCIATED_RESET stream_resetn] $clk
    set_property CONFIG.POLARITY ACTIVE_LOW $rst
    connect_bd_net $pin $clk
    connect_bd_net [get_bd_pins $cell/axi_aresetn] $rst
    set high [get_property LEFT [get_bd_pins $cell/usr_irq_req]]
    fixed $cell/usr_irq_req [expr {$high eq "" ? 1 : $high + 1}] 0
}

create_project $role $output -part $part
foreach diagram $diagrams {
    create_bd_design $diagram
    draw $diagram $cfg
    validate_bd_design
    save_bd_design
    write_bd_tcl -force [file join $output $diagram.tcl]
    set bd [get_files $diagram.bd]
    set wrapper [make_wrapper -files $bd -top]
    if {[llength $wrapper] != 1 || ![file isfile $wrapper]} {error "Missing wrapper for $diagram"}
    add_files -norecurse $wrapper
}
set_property top [lindex $diagrams 0]_wrapper [current_fileset]
close_project
open_project [file join $output $role.xpr]
report_ip_status -file [file join $output ip-status.txt]
foreach diagram $diagrams {
    open_bd_design [get_files $diagram.bd]
    validate_bd_design -force
    puts "REOPEN_PASS $diagram cells=[llength [get_bd_cells]]"
    close_bd_design [current_bd_design]
}
close_project
