proc setlines {scl_low sda_low} {
    variable v; variable out; variable controls
    set controls [expr {($controls & 12) | $scl_low | ($sda_low<<1)}]
    set_property OUTPUT_VALUE [format %x $controls] $out
    commit_hw_vio $v
}
proc pins {} {
    variable v; variable in
    refresh_hw_vio $v
    if {[llength $in] == 1} {return [scan [get_property INPUT_VALUE $in] %x]}
    set bits {}
    foreach probe $in {
        set name [string tolower [get_property NAME $probe]]
        foreach signal {scl sda} {
            if {[string match *$signal* $name]} {
                dict set bits $signal [scan [get_property INPUT_VALUE $probe] %x]
            }
        }
    }
    if {[dict size $bits] != 2} {error "Cannot identify SCCB SCL and SDA readback probes"}
    return [expr {[dict get $bits scl] | ([dict get $bits sda] << 1)}]
}
proc highclk {} {
    variable controls
    setlines 0 [expr {($controls>>1)&1}]
    for {set i 0} {$i < 20} {incr i} {
        if {[pins] & 1} {return}
        after 5
    }
    error "SCL did not rise"
}
proc setpower {en} {
    variable controls; variable v; variable out
    set controls [expr {($controls & 11) | ($en << 2)}]
    set_property OUTPUT_VALUE [format %x $controls] $out
    commit_hw_vio $v
    after 300
}
proc sendbyte {b} {
    for {set i 7} {$i >= 0} {incr i -1} {
        set low [expr {!(($b >> $i) & 1)}]
        setlines 1 $low
        highclk
        setlines 1 $low
    }
    setlines 1 0
    highclk
    set ack [expr {!([pins] & 2)}]
    setlines 1 0
    return $ack
}
proc writebyte {addr value} {
    setlines 0 0
    highclk
    if {!([pins] & 2)} {error "SDA stuck low"}
    setlines 0 1
    setlines 1 1
    set ack1 [sendbyte [expr {$addr<<1}]]
    set ack2 [sendbyte $value]
    setlines 1 1
    highclk
    setlines 0 0
    puts [format "WRITE 0x%02X <- 0x%02X address_ack=%d data_ack=%d" $addr $value $ack1 $ack2]
    if {!$ack1 || !$ack2} {error "I2C write NACK"}
}
proc startbus {} {
 setlines 0 0
 highclk
 if {!([pins]&2)} {error "SDA stuck low at START"}
 setlines 0 1
 setlines 1 1
}
proc stopbus {} {
 setlines 1 1
 highclk
 setlines 0 0
}
proc recvbyte {ack} {
 set v 0
 setlines 1 0
 for {set i 0} {$i < 8} {incr i} {
  highclk
  set v [expr {($v<<1) | !!([pins]&2)}]
  setlines 1 0
 }
 setlines 1 $ack
 highclk
 setlines 1 $ack
 setlines 1 0
 return $v
}
proc readid {addr reg} {
 try {
  startbus
  foreach b [list [expr {$addr<<1}] [expr {($reg>>8)&255}] [expr {$reg&255}]] {
   if {![sendbyte $b]} {error [format "NACK writing 0x%02x" $b]}
  }
  startbus
  if {![sendbyte [expr {($addr<<1)|1}]]} {error "NACK read address"}
  set hi [recvbyte 1]
  set lo [recvbyte 0]
  return [expr {($hi<<8)|$lo}]
 } finally {catch {stopbus}}
}
