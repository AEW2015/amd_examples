# Run with vivado -mode gui -source open.tcl -tclargs ku040 (or scu200).
proc open_camera_catalog {folder board} {
    if {$board ni {ku040 scu200}} {error "Choose ku040 or scu200"}
    set design [format %s_catalog $board]
    open_project [file join $folder $board project $design.xpr]
    open_bd_design [get_files $design.bd]
    puts "CATALOG_DIAGRAM_OPEN $board [current_bd_design] [get_property PART [current_project]]"
    set snapshot [file join $folder $design.svg]
    if {![file exists $snapshot]} {
        regenerate_bd_layout
        write_bd_layout -force -format svg -orientation portrait $snapshot
    }
}
open_camera_catalog [file dirname [file normalize [info script]]] [lindex $argv 0]
