# Read-only. Estimate the running PL clock against the host clock over 5 s.
# USB/JTAG scheduling and host timer resolution limit the result's precision.
connect
after 500
targets -set -filter {name =~ "APU*"}
proc sample {} {
    set a [clock microseconds]
    set count [lindex [mrd -force -value 0x43c0001c] 0]
    set b [clock microseconds]
    return [list [expr {($a+$b)/2}] $count [expr {$b-$a}]]
}
set status [lindex [mrd -force -value 0x43c00004] 0]
if {($status & 0xffff0001) != 0xb7100001} { error "Not a running BX71" }
lassign [sample] t0 c0 span0
after 5000
lassign [sample] t1 c1 span1
set dt [expr {$t1-$t0}]
set cycles [expr {($c1-$c0) & 0xffffffff}]
puts [format {BX71 CLOCK: %u cycles, %u us, %.3f MHz (read spans %u and %u us)} $cycles $dt [expr {double($cycles)/$dt}] $span0 $span1]
disconnect
exit
