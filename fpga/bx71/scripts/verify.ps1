# Last updated 2026-12-25 16:09 +08:00
param(
    [string]$VivadoBin = "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin",
    [string[]]$Apps = @("rv32i_selftest","hdmi_demo","stopwatch","freertos_demo"),
    [switch]$SkipUnit,
    [string]$Work
)
$ErrorActionPreference = "Stop"
$env:PROCESSOR_ARCHITECTURE = "AMD64"
$board = Split-Path $PSScriptRoot -Parent
$repo = (Resolve-Path "$board\..\..").Path
$rtl = "$repo\fpga\rtl"
if (!$Work) { $Work = "$board\out\verify" }
$Work = (New-Item -ItemType Directory -Force -Path $Work).FullName
$checks = @{
    rv32i_selftest = @("RV32I_SELFTEST: PASS (7/7)")
    hdmi_demo = @("HDMI_TEXT: PASS","Hello world, pi=3.141593","RV32I_SELFTEST: PASS (7/7)")
    stopwatch = @("TRAP_SELFTEST: PASS","00:00:01 timer","00:00:02 timer","00:00:03 timer")
    freertos_demo = @("FreeRTOS V11.2.0","SWITCH n=4","[RTOS] ticks=","PS name state","LED ON gpio=1","LED OFF gpio=0","LED AUTO","HDMI CLEARED","INFO BX71 RV32I")
}
function Invoke-Bx71Simulation($Name, $Snapshot, $Expected) {
    & "$VivadoBin\xsim.bat" $Snapshot -runall -log "$Name.log"
    $log = Get-Content -Raw -Path "$Name.log"
    if ($LASTEXITCODE -or $log -match 'FATAL|FAIL|TIMEOUT|Fatal:|ERROR:') { throw "Simulation failed: $Name" }
    foreach ($marker in $Expected) {
        if (!$log.Contains($marker)) { throw "$Name missing $marker" }
    }
    Write-Output "PASS $Name"
}
Push-Location $Work
try {
    # Compile the exact same ordered list of SV sources as the Vivado build.
    $sources = @(foreach ($line in (Get-Content "$board\build_bx71_riscv.tcl")) {
        if ($line -match '"\$(rtl_dir|bx71_dir)/([^"]+\.sv)"') {
            if ($Matches[1] -eq 'rtl_dir') { "$rtl/$($Matches[2])" }
            else { "$board/$($Matches[2])" }
        }
    })
    $sources += "$VivadoBin/../data/verilog/src/glbl.v"
    $sources += "$board/rtl/bx71_riscv_ctrl_axi.v"
    $sources += @(Get-ChildItem "$board/tb/*.sv" -Exclude tb_hdmi_io.sv | ForEach-Object FullName)
    Copy-Item "$board\mem\hdmi_font.mem" . -Force
    & "$VivadoBin\xvlog.bat" -sv -d HDMI_SIM -i "$rtl/core" -i "$rtl/bus" -i "$rtl/define" -i "$rtl/config" @sources
    if ($LASTEXITCODE) { throw "RTL compile failed" }
    & "$VivadoBin\xelab.bat" --timescale 1ns/1ps -L xpm -top tb_bx71_riscv_subsys -top glbl -snapshot bx71_soc
    if ($LASTEXITCODE) { throw "SoC elaboration failed" }
    foreach ($app in $Apps) {
        if (!$checks.ContainsKey($app)) { throw "Unknown app $app" }
        & "$repo\software\bx71_sdk\build_app.ps1" -AppDir "$repo\software\bx71_tests\$app" -OutName $app -OutputDir $Work -Sim
        Copy-Item "$app.mem" bin_init.mem -Force
        Invoke-Bx71Simulation $app bx71_soc ($checks[$app] + '[SIM DONE]')
    }
    if (!$SkipUnit) {
        $units = [ordered]@{ core_csr='CSR_TEST: PASS'; machine_traps='MACHINE_TRAPS: PASS'; clint='CLINT PASS'; uart_bridge='UART_BRIDGE PASS'; hdmi='HDMI PASS' }
        foreach ($name in $units.Keys) {
            & "$VivadoBin\xelab.bat" --timescale 1ns/1ps -top "tb_$name" -snapshot "snap_$name"
            if ($LASTEXITCODE) { throw "Elaboration failed for $name" }
            Invoke-Bx71Simulation $name "snap_$name" @($units[$name])
        }
        & "$board/tb/tb_hdmi_io.ps1" -VivadoBin $VivadoBin -Work "$Work/hdmi_io"
        Write-Output "PASS hdmi_io"
    }
} finally { Pop-Location }
