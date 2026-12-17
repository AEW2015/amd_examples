set src [file normalize $::env(BAYER_SRC)]
foreach {define value} {MAX_COLS 2048 MAX_ROWS 1080 SAMPLES_PER_CLOCK 2 MAX_DATA_WIDTH 12} {
    set fp [open [file join $src v_demosaic_config.h] r]
    set config [read $fp]
    close $fp
    if {![regexp -line "^#define +$define +$value *$" $config]} {error "Expected $define $value"}
}
open_project bayer
set_top v_demosaic
open_solution sol
set_part xcsu200p-sbva1024-2-e
foreach f [concat [glob -directory $src *.cpp *.h] [glob -directory [file join $src hls] *.h]] {
 add_files -cflags "-I $src/hls -I $src" $f
}
create_clock -period 10 -name ap_clk
config_rtl -module_prefix bayer12_
csynth_design
exit
