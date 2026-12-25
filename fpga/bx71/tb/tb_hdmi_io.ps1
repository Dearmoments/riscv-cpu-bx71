# Last updated 2026-12-25 16:01 +08:00
# Run the physical transmitter models in their own work library (no HDMI_SIM).
param(
    [string]$VivadoBin = "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin",
    [string]$Work = "$PSScriptRoot\..\out\hdmi_io"
)
$ErrorActionPreference = 'Stop'
if (!$env:PROCESSOR_ARCHITECTURE) { $env:PROCESSOR_ARCHITECTURE = 'AMD64' }
$board = Split-Path -Parent $PSScriptRoot
$directory = (New-Item -ItemType Directory -Force -Path $Work).FullName
Push-Location $directory
try {
    Copy-Item -LiteralPath "$board\mem\hdmi_font.mem" -Destination $directory -Force
    & "$VivadoBin\xvlog.bat" -sv "$board\rtl\hdmi_text_console.sv" "$PSScriptRoot\tb_hdmi_io.sv" "$VivadoBin\..\data\verilog\src\glbl.v"
    if ($LASTEXITCODE) { throw 'HDMI IO compile failed' }
    & "$VivadoBin\xelab.bat" -L unisims_ver -L secureip -top tb_hdmi_io -top glbl -snapshot pins
    if ($LASTEXITCODE) { throw 'HDMI IO elaboration failed' }
    & "$VivadoBin\xsim.bat" pins -runall -log hdmi_io.log
    $result = Get-Content -Raw hdmi_io.log
    if ($LASTEXITCODE -or $result -match 'Fatal:|ERROR:' -or $result -notmatch 'HDMI IO PASS') {
        throw 'HDMI IO pin test failed'
    }
} finally { Pop-Location }
