# One-click BX71 (XC7Z010) RV32I Bitstream + Hot-Load + COM14 Live Capture
param(
    [string]$BinFile = ""
)
$ErrorActionPreference = "Continue"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$bx71Dir   = Split-Path -Parent $scriptDir
$xsaPath   = "$bx71Dir\out\bx71_riscv_soc.xsa"
$ps7Path   = "$bx71Dir\out\ps7_init.tcl"

# Extract ps7_init.tcl from exported XSA
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($xsaPath)
$entry = $zip.Entries | Where-Object { $_.Name -eq "ps7_init.tcl" } | Select-Object -First 1
if (-not $entry) { throw "ps7_init.tcl not found inside $xsaPath" }
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $ps7Path, $true)
$zip.Dispose()

# Open COM14 (115200 8N1) to verify relayed output arriving on onboard USB-UART
$port = $null
try {
    $port = New-Object System.IO.Ports.SerialPort "COM14", 115200, "None", 8, "One"
    $port.ReadTimeout = 500
    $port.DtrEnable = $false; $port.RtsEnable = $false
    $port.Open()
    $null = $port.ReadExisting()
    Write-Output "Opened COM14 (115200 8N1) to capture relayed RISC-V stdout."
} catch {
    Write-Output "Warning: could not open COM14: $($_.Exception.Message)"
}

& "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin\xsdb.bat" "$scriptDir\run_bx71_riscv.tcl" $BinFile 2>&1

if ($port -and $port.IsOpen) {
    Start-Sleep -Milliseconds 300
    $comOut = $port.ReadExisting()
    $port.Close()
    Write-Output "`n=== RELAYED OUTPUT RECEIVED ON HOST COM14 (115200 8N1) ==="
    Write-Output $comOut
}
