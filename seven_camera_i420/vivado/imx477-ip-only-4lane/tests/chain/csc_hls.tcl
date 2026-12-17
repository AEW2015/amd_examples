set src [file normalize $::env(CSC_SRC)]
foreach {define value} {MAX_COLS 2048 MAX_ROWS 1080 SAMPLES_PER_CLOCK 2 MAX_DATA_WIDTH 12 ENABLE_420 1 ENABLE_WINDOW 1} {
    set fp [open [file join $src v_csc_config.h] r]
    set config [read $fp]
    close $fp
    if {![regexp -line "^#define +$define +$value *$" $config]} {error "Expected $define $value"}
}
open_project csc
set_top v_csc
open_solution sol
set_part xcsu200p-sbva1024-2-e
foreach f [concat [glob -directory $src *.cpp *.h] [glob -directory [file join $src hls] *.h]] {
 add_files -cflags "-I $src/hls -I $src" $f
}
create_clock -period 10 -name ap_clk
config_rtl -module_prefix csc12_
csynth_design
exit
