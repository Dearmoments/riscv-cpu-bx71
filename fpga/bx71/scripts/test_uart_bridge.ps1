param([string]$VivadoBin = "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin")
$ErrorActionPreference = 'Stop'
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
$board = Split-Path $PSScriptRoot -Parent
$rtl = Join-Path $board '..\rtl'
$build = New-Item -ItemType Directory -Force -Path "$board\out\uart_sim"
Push-Location $build.FullName
try {
    & "$VivadoBin\xvlog.bat" -sv "$rtl\bus\avl_bus_interface.sv" "$rtl\peripheral\uart.sv" "$board\rtl\bx71_riscv_ctrl_axi.v" "$board\tb\tb_uart_bridge.sv"
    if ($LASTEXITCODE) { throw 'UART compilation failed.' }
    & "$VivadoBin\xelab.bat" --timescale 1ns/1ps tb_uart_bridge -s bridge_test
    if ($LASTEXITCODE) { throw 'UART elaboration failed.' }
    & "$VivadoBin\xsim.bat" bridge_test -runall -log uart_sim.log
    if ($LASTEXITCODE -or !(Select-String -Quiet -Path uart_sim.log -Pattern 'UART_BRIDGE PASS')) {
        throw 'UART bridge simulation failed.'
    }
} finally { Pop-Location }
