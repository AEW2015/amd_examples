# Start in a new Vivado window, after generating project/ with build.tcl.
proc open_imx477_project {base} {
    open_project [file join $base project imx477_ip_only_4lane.xpr]
    open_bd_design [get_files imx477_ip_only_4lane.bd]
    validate_bd_design
    source [file join $base verify.tcl]
    if {[llength [get_ips -quiet -filter {IS_LOCKED == 1}]]} {error "Locked generated IP"}
    puts "IMX_OPEN [current_bd_design] [get_property TOP [current_fileset]]"
    report_ip_status -file [file join [pwd] imx477_4lane_ip_status.rpt]
    if {![file exists [file join $base imx477-4lane.svg]]} {
        regenerate_bd_layout
        write_bd_layout -force -format svg -orientation portrait [file join $base imx477-4lane.svg]
    }
}
open_imx477_project [file dirname [file normalize [info script]]]
