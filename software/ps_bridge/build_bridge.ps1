param([string]$ToolDir = $env:ARM_GNU_BIN)
$ErrorActionPreference = 'Stop'
if (!$ToolDir) {
    $local = Get-ChildItem 'E:\100ProgramSoftware\stm32\stm32cubide\STM32CubeIDE_*\STM32CubeIDE\plugins\*gnu-tools*\tools\bin\arm-none-eabi-as.exe' -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($local) { $ToolDir = $local.DirectoryName }
    else { $ToolDir = (Get-Command arm-none-eabi-as.exe).Source | Split-Path }
}
& "$ToolDir\arm-none-eabi-as.exe" -mcpu=cortex-a9 "$PSScriptRoot\bridge.S" -o "$PSScriptRoot\bridge.o"
if ($LASTEXITCODE) { throw 'Failed to assemble the UART bridge.' }
& "$ToolDir\arm-none-eabi-ld.exe" -Ttext=0x1000 -e _start -nostdlib "$PSScriptRoot\bridge.o" -o "$PSScriptRoot\bridge.elf"
if ($LASTEXITCODE) { throw 'Failed to link the UART bridge.' }
& "$ToolDir\arm-none-eabi-objdump.exe" -d "$PSScriptRoot\bridge.elf" | Set-Content "$PSScriptRoot\bridge.dis" -Encoding ascii
if ($LASTEXITCODE) { throw 'Failed to disassemble the UART bridge.' }
Write-Output "Cortex-A9 OCM bridge ready at $PSScriptRoot\bridge.elf"
