# Last updated 2026-12-25 16:08 +08:00. No QSPI or SD writes.
param(
    [string]$BinFile = "",
    [ValidateSet("rv32i_selftest","hdmi_demo","stopwatch","freertos_demo")]
    [string]$App = "freertos_demo",
    [string]$Port = "COM14",
    [string]$VivadoBin = "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin",
    [string]$OutDir,
    [int]$Seconds = 4,
    [switch]$Hot,
    [switch]$TestShell,
    [switch]$NoCapture
)
$ErrorActionPreference = 'Stop'
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
$board = Split-Path $PSScriptRoot -Parent
$repo = (Resolve-Path "$board\..\..").Path
if (!$OutDir) { $OutDir = "$board\out" }
$OutDir = (Resolve-Path $OutDir).Path
$bundled = !$BinFile
if ($TestShell) { $Seconds = [Math]::Max($Seconds, 8) }
if ($bundled) {
    & "$repo\software\bx71_sdk\build_app.ps1" -AppDir "$repo\software\bx71_tests\$App" -OutName $App -OutputDir "$OutDir\apps"
    $BinFile = "$OutDir\apps\$App.bin"
}
$BinFile = (Resolve-Path $BinFile).Path
& "$repo\software\ps_bridge\build_bridge.ps1"
$bridge = "$repo\software\ps_bridge\bridge.elf"
if (!$Hot) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead("$OutDir\bx71_riscv_soc.xsa")
    try {
        $entry = $zip.Entries | Where-Object Name -eq "ps7_init.tcl" | Select-Object -First 1
        if (!$entry) { throw "ps7_init.tcl missing from XSA" }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, "$OutDir\ps7_init.tcl", $true)
    } finally { $zip.Dispose() }
}
$serial = $null
try {
    if (!$NoCapture) {
        $serial = [System.IO.Ports.SerialPort]::new($Port,115200,'None',8,'One')
        $serial.ReadBufferSize = 65536
        $serial.WriteTimeout = 1000
        $serial.Open()
        $serial.DiscardInBuffer()
    }
    $mode = if ($Hot) { 'hot' } else { 'full' }
    $loader = & "$VivadoBin\xsdb.bat" "$PSScriptRoot\run_bx71_riscv.tcl" $BinFile $bridge $OutDir $mode 2>&1
    $loader | ForEach-Object { Write-Output "$_" }
    if ($LASTEXITCODE -or !($loader -match 'BX71 RUN ')) { throw "BX71 download failed" }
    if ($NoCapture) { return }
    $text = [System.Text.StringBuilder]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $commands = @("ps","led on","led off","clear","info","led auto")
    $next = 0
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
        if ($TestShell -and $next -lt $commands.Length -and $clock.Elapsed.TotalSeconds -ge ($next + 0.5)) {
            $serial.WriteLine($commands[$next])
            $next++
        }
        $chunk = $serial.ReadExisting()
        if ($chunk) {
            [void]$text.Append($chunk)
            Write-Host -NoNewline $chunk
        }
        Start-Sleep -Milliseconds 40
    }
    $output = $text.ToString()
    # During XSDB startup the previous program can still send telemetry.
    # Keep only the current boot in acceptance logs.
    $markers = @{
        rv32i_selftest = @('=== BX71 RV32I SELFTEST', 'RV32I_SELFTEST: PASS (7/7)')
        hdmi_demo = @('Hello world, pi=3.141593','HDMI_TEXT: PASS','RV32I_SELFTEST: PASS (7/7)')
        stopwatch = @('TRAP_SELFTEST: PASS', '00:00:01 timer_accept_cycles=', 'handler_cycles=')
        freertos_demo = @('FreeRTOS V11.2.0','SWITCH n=16','[RTOS] ticks=')
    }
    if ($bundled) {
        $start = $output.IndexOf($markers[$App][0])
        if ($start -ge 0) { $output = $output.Substring($start) }
    }
    $log = Join-Path $OutDir ("{0}-{1:yyyyMMdd-HHmmss}.txt" -f [IO.Path]::GetFileNameWithoutExtension($BinFile),(Get-Date))
    [IO.File]::WriteAllText($log,$output)
    Write-Output "Serial log $log"
    if (!$output -or $output -match "FAIL|FATAL|UNEXPECTED_TRAP") { throw "Serial output missing or failed" }
    if ($bundled) {
        foreach ($required in $markers[$App]) {
            if (!$output.Contains($required)) { throw "Boot check missing $required" }
        }
    }
    if ($TestShell) {
        foreach ($marker in 'PS name state','LED ON gpio=1','LED OFF gpio=0','HDMI CLEARED','INFO BX71 RV32I','LED AUTO','[RTOS] ticks=') {
            if (!$output.Contains($marker)) { throw "Shell response missing $marker" }
        }
        Write-Output "SHELL PASS"
    }
} finally {
    if ($serial) { $serial.Dispose() }
}
