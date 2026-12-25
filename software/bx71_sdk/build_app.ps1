param(
    [Parameter(Mandatory = $true)]
    [string]$AppDir,
    [string]$OutName = "app",
    [string]$OutputDir,
    [switch]$Sim,
    [int]$CpuHz = 50000000
)

$ErrorActionPreference = "Stop"

$SdkDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir = Resolve-Path "$SdkDir\..\.."
$Bx71Dir = Resolve-Path "$RepoDir\.."
$GccDir  = "$Bx71Dir\tools\xpack-riscv-none-elf-gcc-15.2.0-1\bin"
$Python  = "E:\100ProgramSoftware\python\python.exe"

$Gcc     = "$GccDir\riscv-none-elf-gcc.exe"
$ObjCopy = "$GccDir\riscv-none-elf-objcopy.exe"
$ObjDump = "$GccDir\riscv-none-elf-objdump.exe"
$Size    = "$GccDir\riscv-none-elf-size.exe"

if (-not (Test-Path $Gcc)) { throw "RISC-V GCC not found at $Gcc" }
if (-not (Test-Path $Python)) { throw "Python not found at $Python" }

$ResolvedApp = (Resolve-Path $AppDir).Path
$MainC = Join-Path $ResolvedApp "main.c"
if (-not (Test-Path $MainC)) { throw "main.c not found in $ResolvedApp" }

if (!$OutputDir) { $OutputDir = $ResolvedApp }
$OutputDir = (New-Item -ItemType Directory -Force -Path $OutputDir).FullName
$OutElf = Join-Path $OutputDir "$OutName.elf"
$OutBin = Join-Path $OutputDir "$OutName.bin"
$OutDis = Join-Path $OutputDir "$OutName.dis"
$OutMem = Join-Path $OutputDir "$OutName.mem"

$Flags = @(
    "-march=rv32i_zicsr_zifencei",
    "-msmall-data-limit=0",
    "-mno-relax",
    "-DBX71_CPU_HZ=${CpuHz}u",
    "-mabi=ilp32",
    "-O2",
    "-ffreestanding",
    "-fno-builtin",
    "-ffunction-sections",
    "-fdata-sections",
    "-nostdlib",
    "-Wall",
    "-Wextra",
    "-I$SdkDir",
    "-T", "$SdkDir\bx71_link.ld",
    "-Wl,--gc-sections"
)

if ($Sim) { $Flags += "-DBX71_SIM" }
$Sources = @("$SdkDir\start.S") + @(Get-ChildItem -LiteralPath $ResolvedApp -File |
    Where-Object { $_.Extension -in '.c', '.S' } | Sort-Object Name | ForEach-Object FullName)
if (Test-Path "$ResolvedApp\FreeRTOSConfig.h") {
    $Kernel = "$RepoDir\software\freertos"
    $Port = "$Kernel\portable\GCC\RISC-V"
    $Flags += @("-I$ResolvedApp", "-I$Kernel\include", "-I$Port",
                "-I$Port\chip_specific_extensions\RISCV_MTIME_CLINT_no_extensions")
    $Sources += @("$Kernel\tasks.c", "$Kernel\queue.c", "$Kernel\list.c", "$Kernel\timers.c",
                  "$Kernel\portable\MemMang\heap_4.c", "$Port\port.c", "$Port\portASM.S")
}

Write-Output "=== Building $OutName from $ResolvedApp ==="
& $Gcc @Flags @Sources -lgcc -o $OutElf
if ($LASTEXITCODE -ne 0) { throw "GCC failed with exit code $LASTEXITCODE" }

& $ObjCopy -O binary -S $OutElf $OutBin
if ($LASTEXITCODE -ne 0) { throw "objcopy failed with exit code $LASTEXITCODE" }

& $ObjDump -d $OutElf | Set-Content -Path $OutDis -Encoding ascii
if ($LASTEXITCODE -ne 0) { throw "objdump failed with exit code $LASTEXITCODE" }

$BinSize = (Get-Item $OutBin).Length
if ($BinSize -gt 131072) {
    throw "Binary size $BinSize bytes exceeds 128 KB BRAM (131072 bytes)!"
}

& $Size $OutElf
& $Python "$SdkDir\bin2mem.py" $OutBin $OutMem 32768
if ($LASTEXITCODE -ne 0) { throw "bin2mem.py failed with exit code $LASTEXITCODE" }

Write-Output "Build OK: $OutBin ($BinSize bytes)"
