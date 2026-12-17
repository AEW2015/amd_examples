source [lindex $argv 0]
set words [imx::csc_words]
if {[llength $words]!=36 || [lrange $words 0 7] ne {0 3 2028 1080 0 2027 0 1079}} {
    error "Expected VPSS RGB to 420 at 2028 x 1080"
}
set addr 0x10
foreach word $words {
    puts [format "%08x%08x" $addr [expr {$word & 0xffffffff}]]
    incr addr 8
}
puts 0000000000000081
