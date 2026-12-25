param(
    [Parameter(Mandatory = $true)]
    [string]$AppDir,
    [string]$OutName = "app"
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

$OutElf = Join-Path $ResolvedApp "$OutName.elf"
$OutBin = Join-Path $ResolvedApp "$OutName.bin"
$OutDis = Join-Path $ResolvedApp "$OutName.dis"
$OutMem = Join-Path $ResolvedApp "$OutName.mem"

$Flags = @(
    "-march=rv32i_zicsr",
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

Write-Output "=== Building $OutName from $ResolvedApp ==="
& $Gcc @Flags "$SdkDir\start.S" $MainC -lgcc -o $OutElf
if ($LASTEXITCODE -ne 0) { throw "GCC failed with exit code $LASTEXITCODE" }

& $ObjCopy -O binary -S $OutElf $OutBin
if ($LASTEXITCODE -ne 0) { throw "objcopy failed with exit code $LASTEXITCODE" }

& $ObjDump -d $OutElf | Set-Content -Path $OutDis -Encoding ascii
if ($LASTEXITCODE -ne 0) { throw "objdump failed with exit code $LASTEXITCODE" }

$BinSize = (Get-Item $OutBin).Length
if ($BinSize -gt 65536) {
    throw "Binary size $BinSize bytes exceeds 64 KB BRAM (65536 bytes)!"
}

& $Size $OutElf
& $Python "$SdkDir\bin2mem.py" $OutBin $OutMem 16384
if ($LASTEXITCODE -ne 0) { throw "bin2mem.py failed with exit code $LASTEXITCODE" }

Write-Output "Build OK: $OutBin ($BinSize bytes)"
