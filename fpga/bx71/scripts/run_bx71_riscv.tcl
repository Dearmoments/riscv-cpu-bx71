# BX71 XC7Z010. XSDB 2024.2. Only volatile FPGA configuration, BRAM and OCM.
# Usage: xsdb run_bx71_riscv.tcl program.bin bridge.elf out_dir [hot]
if {$argc < 3} { error "Missing firmware, UART bridge ELF or output directory" }
lassign $argv bin bridge out mode
set n [file size $bin]
if {$n < 4 || $n > 131072} { error "RV32I image must be 4..131072 bytes" }
set ctrl 0x43c00000
set ram  0x40000000
proc rd {a} { return [lindex [mrd -force -value $a] 0] }
proc wr {a v} { mwr -force $a $v }
connect
after 500
configparams force-mem-access 1
set chain [jtag targets]
if {![regexp -nocase {xc7z010.*13722093} $chain]} { error "Expected a BX71 XC7Z010" }
targets -set -nocase -filter {name =~ "*A9*#0"}
catch {stop}
if {$mode ne "hot"} {
    catch {rst -processor}
    targets -set -filter {name =~ "APU*"}
    source [file join $out ps7_init.tcl]
    ps7_init
    fpga -file [file join $out bx71_riscv_soc.bit]
    ps7_post_config
}
if {(([rd 0x43c00004] >> 16) & 0xffff) != 0xb710} { error "Control bridge not responding" }
set hz [rd 0x43c0002c]
if {$hz != 50000000} { error "Expected M5 50 MHz hardware. Re-run without -Hot." }
wr $ctrl 2
wr $ctrl 0
# Check both halves are physically independent before loading code.
wr $ram 0x1234
wr 0x40010000 0x5678
if {[rd $ram] != 0x1234 || [rd 0x40010000] != 0x5678} { error "128 KiB RAM test failed" }
wr 0x40010000 0
dow -data $bin $ram
set f [open $bin rb]
binary scan [read $f 4] i first
close $f
if {([rd $ram] & 0xffffffff) != ($first & 0xffffffff)} { error "BRAM load failed" }
targets -set -nocase -filter {name =~ "*A9*#0"}
catch {stop}
dow $bridge
# Reset only the PS UART FIFOs. UART1 remains mapped to MIO48/49.
wr 0xe0001000 0x117
after 2
wr $ctrl 1
con
after 120
puts [format {BX71 RUN %s (%d bytes) 128KiB OK PC=%08X cycles=%u tx=%u GPIO=%08X} [file tail $bin] $n [rd 0x43c00020] [rd 0x43c0001c] [rd 0x43c00010] [rd 0x43c00014]]
disconnect
exit
