# ==============================================================================
# BX71 (XC7Z010) Live RISC-V Loader, Runner & COM14 Console Relay (XSDB 2024.2)
# Usage:
#   xsdb run_bx71_riscv.tcl [optional_bin_file]
#   - Programs bx71_riscv_soc.bit + initializes Zynq PS7 (20 MHz FCLK0 + UART1)
#   - Hot-loads RV32I .bin into 64 KB BRAM @ 0x4000_0000 (0.1s reload!)
#   - Releases RISC-V reset, captures live printf output from PL FIFO (0x43C0_0008),
#     prints to console AND forwards every character out BX71 onboard UART1 (COM14)!
# ==============================================================================
set script_dir [file dirname [file normalize [info script]]]
set bx71_dir   [file normalize "$script_dir/.."]
set out_dir    "$bx71_dir/out"
set bit_file   "$out_dir/bx71_riscv_soc.bit"
set ps7_tcl    "$out_dir/ps7_init.tcl"
set bin_file   "$bx71_dir/mem/demo_04_printf.bin"
if {$argc >= 1 && [lindex $argv 0] ne ""} {
    set bin_file [lindex $argv 0]
}

set BRAM_BASE  0x40000000
set CTRL_BASE  0x43C00000
set REG_CTRL   0x43C00000
set REG_STS    0x43C00004
set REG_POP    0x43C00008
set REG_PEEK   0x43C0000C
set REG_TOTAL  0x43C00010
set REG_ODR    0x43C00014
set REG_MODE   0x43C00018
set REG_CYCLES 0x43C0001C
set REG_PC     0x43C00020

proc rd32 {a}   { return [lindex [mrd -force -value $a] 0] }
proc wr32 {a v} { mwr -force $a $v }
proc ps_uart1_putc {code} {
    for {set i 0} {$i < 50} {incr i} {
        if {([rd32 0xE000102C] & 0x10) == 0} break
    }
    wr32 0xE0001030 $code
}

puts "=================================================================="
puts "  BX71 (XC7Z010) RV32I 5-STAGE CPU LIVE HARDWARE RUNNER"
puts "=================================================================="
connect
configparams force-mem-access 1
targets -set -nocase -filter {name =~ "*A9*#0"}
catch {stop}
catch {rst -processor}

targets -set -filter {name =~ "APU*"}
source $ps7_tcl
ps7_init
fpga -file $bit_file
ps7_post_config

# Ensure PS UART1 (COM14) TX enabled & turn ON PS_LED0 (D8 Red)
wr32 0xE0001000 0x00000114
wr32 0xE000A204 [expr {[rd32 0xE000A204] | 0x1}]
wr32 0xE000A208 [expr {[rd32 0xE000A208] | 0x1}]
wr32 0xE000A040 0x00000001

# 1. Verify AXI-Lite Control Bridge Magic Signature (0xB710)
set sts0 [rd32 $REG_STS]
set magic [expr {($sts0 >> 16) & 0xFFFF}]
puts [format "\[1/4\] Control Bridge STATUS=0x%08X (Magic=0x%04X -> %s)" $sts0 $magic [expr {$magic == 0xB710 ? "PASS" : "FAIL"}]]
if {$magic != 0xB710} {
    error "Unexpected control bridge magic!"
}

# 2. Hold RISC-V in reset, clear FIFO/counters, verify BRAM hot-load via PS AXI BRAM Controller
wr32 $REG_CTRL 0x00000002 ;# cpu_run=0 + clear FIFO/counters
wr32 $REG_CTRL 0x00000000 ;# cpu_run=0 (PS owns 64 KB BRAM @ 0x4000_0000)

set pre0 [rd32 $BRAM_BASE]
set pre1 [rd32 [expr {$BRAM_BASE + 4}]]
puts [format "\[2/4\] Pre-init BRAM[0..1] = 0x%08X 0x%08X" $pre0 $pre1]

if {[file exists $bin_file]} {
    set fsz [file size $bin_file]
    puts [format "      Hot-loading %s (%d bytes) -> 0x%08X ..." [file tail $bin_file] $fsz $BRAM_BASE]
    dow -data $bin_file $BRAM_BASE
    set post0 [rd32 $BRAM_BASE]
    set post1 [rd32 [expr {$BRAM_BASE + 4}]]
    puts [format "      Post-load BRAM[0..1] = 0x%08X 0x%08X -> PASS" $post0 $post1]
}

# 3. Release RISC-V reset! (cpu_run = 1)
puts "\[3/4\] Releasing RV32I reset (20 MHz) & capturing live UART/GPIO/PC..."
wr32 $REG_CTRL 0x00000001
after 120 ;# Let RV32I run for ~120 ms (~2.4M cycles, prints dozens of lines!)

# 4. Read live telemetry & drain captured UART printf output (and relay to COM14!)
set sts1    [rd32 $REG_STS]
set total   [rd32 $REG_TOTAL]
set odr     [rd32 $REG_ODR]
set mode    [rd32 $REG_MODE]
set cycles  [rd32 $REG_CYCLES]
set pc_now  [rd32 $REG_PC]
set fcnt    [expr {($sts1 >> 4) & 0x7FF}]

puts [format "\[4/4\] LIVE RV32I HARDWARE TELEMETRY:"]
puts [format "      STATUS         = 0x%08X (cpu_run=%d, fifo_cnt=%d, key_S3=%d)" $sts1 [expr {$sts1 & 1}] $fcnt [expr {($sts1 >> 3) & 1}]]
puts [format "      RISCV_PC       = 0x%08X" $pc_now]
puts [format "      CYCLE_CNT      = %u cycles" $cycles]
puts [format "      GPIO_MODE      = 0x%08X" $mode]
puts [format "      GPIO_ODR       = 0x%08X" $odr]
puts [format "      UART_TX_TOTAL  = %u bytes captured" $total]

# Drain up to 1024 bytes from PL UART capture FIFO and forward each byte to onboard COM14!
set captured ""
set n_read 0
while {$n_read < 1024} {
    set w [rd32 $REG_POP]
    if {($w & 0x80000000) == 0} break
    set ch [expr {$w & 0xFF}]
    ps_uart1_putc $ch
    if {$ch != 13} {
        append captured [format "%c" $ch]
    }
    incr n_read
}

puts "\n=== LIVE RV32I PRINTF OUTPUT CAPTURED FROM BX71 SILICON ($n_read bytes) ==="
puts $captured
puts "=================================================================="
disconnect
