#Requires -Version 5.1
<#
.SYNOPSIS
    Configure and build the ULP RISC-V / LP core firmware with CMake + Ninja.

.DESCRIPTION
    Thin wrapper around "cmake -G Ninja" and "cmake --build".  The arguments of
    the former SCons build (CHIP, SDK_VERSION, APPNAME, HW_VERSION) are still
    accepted under the same names.

.EXAMPLE
    .\build.ps1
    .\build.ps1 -Chip esp32p4 -HwVersion 3
    .\build.ps1 -SdkVersion V5          (major version: newest sdk/v5.x tree)
    .\build.ps1 -SdkVersion v5.5.6      (exact tree)
    .\build.ps1 -Clean
    .\build.ps1 -Target clean
    .\build.ps1 -VerboseOutput
#>
param(
    # PowerShell parameter names are case insensitive, so -Chip also works for
    # the former SCons CHIP= argument.
    [string]$Chip = 'esp32s3',

    # V6 / V5 (newest matching tree below sdk/) or an exact directory (v6.1.1)
    [Alias('SDK_VERSION')]
    [string]$SdkVersion = 'V6',

    # -AppName also accepts the former SCons spelling APPNAME
    [string]$AppName = 'ulp-riscv',

    [Alias('HW_VERSION')]
    [string]$HwVersion = '',

    # riscv (esp32s2/s3) or lp_core (the rest), empty: derived from the chip
    [Alias('ULP_TYPE')]
    [string]$UlpType = '',

    [Alias('VERBOSE')]
    [switch]$VerboseOutput,

    # remove the build directory completely before configuring
    [switch]$Clean,

    [string]$BuildDir = 'build',

    # directory that contains riscv32-esp-elf-gcc (default: auto detect)
    [Alias('ULP_TOOLCHAIN_BIN')]
    [string]$ToolchainBin = '',

    # sdkconfig to inherit (e.g. the main ESP-IDF project's); empty: ./sdkconfig
    [Alias('ULP_SDKCONFIG_FILE')]
    [string]$Sdkconfig = '',

    # directory holding the ULP application sources (default: <repo>\src)
    [Alias('ULP_APP_SOURCE_DIR')]
    [string]$AppSourceDir = '',

    # extra build targets, e.g. -Target clean
    [Alias('t')]
    [string[]]$Target = @()
)

$ErrorActionPreference = 'Stop'

function Write-Info([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Fail([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

# --- paths -------------------------------------------------------------------
$root = $PSScriptRoot
if (-not $root) { $root = (Get-Location).Path }
$root = [System.IO.Path]::GetFullPath($root)
$buildPath = [System.IO.Path]::GetFullPath((Join-Path $root $BuildDir))

if (-not $buildPath.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Fail "build directory '$buildPath' is outside of the project '$root'"
}

# Paths given on the command line are resolved against the current directory,
# so they keep working when CMake runs from a different directory.
foreach ($name in 'ToolchainBin', 'Sdkconfig', 'AppSourceDir') {
    $value = Get-Variable -Name $name -ValueOnly
    if ($value -and -not [System.IO.Path]::IsPathRooted($value)) {
        Set-Variable -Name $name -Value ([System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $value)))
    }
}

# --- tools installed by tools/setup_deps.ps1 --------------------------------
# They live inside the checkout so no global PATH change is needed.
foreach ($toolDir in @((Join-Path $root '.tools\cmake\bin'), (Join-Path $root '.tools\ninja'))) {
    if ((Test-Path $toolDir) -and (($env:PATH -split ';') -notcontains $toolDir)) {
        $env:PATH = "$toolDir;$env:PATH"
    }
}

# --- required tools ----------------------------------------------------------
foreach ($tool in 'cmake', 'ninja') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Fail ("'$tool' was not found. Run tools\setup_deps.ps1 -Install " +
                    '(or setup.bat -Install) and try again.')
    }
}

$python = Get-Command python -ErrorAction SilentlyContinue
if (-not $python) { $python = Get-Command python3 -ErrorAction SilentlyContinue }
if (-not $python) {
    Write-Fail "no Python 3 interpreter ('python') found in PATH (required by esp32ulp_mapgen.py)."
}

# --- clean -------------------------------------------------------------------
if ($Clean -and (Test-Path $buildPath)) {
    Write-Info "removing $buildPath"
    Remove-Item $buildPath -Recurse -Force
}

# --- reset the CMake cache when the toolchain selection changed --------------
# Switching the SDK version does not need this: the compiler is the same for
# every tree and the SDK root is resolved again at configure time.
$cacheFile = Join-Path $buildPath 'CMakeCache.txt'
if (Test-Path $cacheFile) {
    $cache = Get-Content $cacheFile -ErrorAction SilentlyContinue
    $cachedTc = (($cache | Select-String '^ULP_TOOLCHAIN_BIN:PATH=' | Select-Object -First 1) -replace '^ULP_TOOLCHAIN_BIN:PATH=', '')

    if ($cachedTc -ne $ToolchainBin) {
        Write-Info "toolchain changed, resetting the CMake cache"
        Remove-Item $cacheFile -Force -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $buildPath 'CMakeFiles') -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- configure ---------------------------------------------------------------
# All settings are passed explicitly, so that a value from a previous run
# cannot survive in the CMake cache.
$configureArgs = @(
    '-S', $root,
    '-B', $buildPath,
    '-G', 'Ninja',
    "-DULP_CHIP=$Chip",
    "-DULP_SDK_VERSION=$SdkVersion",
    "-DULP_APP_NAME=$AppName",
    "-DULP_HW_VERSION=$HwVersion",
    "-DULP_ULP_TYPE=$UlpType",
    "-DULP_TOOLCHAIN_BIN=$ToolchainBin",
    "-DULP_SDKCONFIG_FILE=$Sdkconfig",
    "-DULP_APP_SOURCE_DIR=$AppSourceDir",
    "-DULP_PYTHON_EXECUTABLE=$($python.Source)"
)
if ($VerboseOutput) { $configureArgs += '-DCMAKE_VERBOSE_MAKEFILE=ON' }

Write-Info "cmake configure  (chip: $Chip, sdk: $SdkVersion, app: $AppName)"
& cmake @configureArgs
if ($LASTEXITCODE -ne 0) { Write-Fail 'CMake configure failed' }

# --- build -------------------------------------------------------------------
$buildArgs = @('--build', $buildPath)
if ($Target.Count -gt 0) { $buildArgs += @('--target') + $Target }
if ($VerboseOutput) { $buildArgs += '--verbose' }

Write-Info "cmake --build $buildPath"
& cmake @buildArgs
$buildExitCode = $LASTEXITCODE

$stopwatch.Stop()

# --- summary -----------------------------------------------------------------
if ($buildExitCode -eq 0 -and $Target.Count -eq 0) {
    Write-Host ''
    foreach ($extension in 'elf', 'bin', 'map', 'sym', 'h', 'ld') {
        $artifact = Join-Path $buildPath ("$AppName.$extension")
        if (Test-Path $artifact) {
            $size = (Get-Item $artifact).Length
            Write-Host ("  {0,-6} {1,8} bytes  {2}" -f $extension, $size, $artifact)
        }
    }
    Write-Host ''
}

if ($buildExitCode -eq 0) {
    Write-Host ("[SUCCESS] Took {0:N2} seconds" -f $stopwatch.Elapsed.TotalSeconds) -ForegroundColor Green
    exit 0
}

Write-Host ("[FAILURE] Took {0:N2} seconds" -f $stopwatch.Elapsed.TotalSeconds) -ForegroundColor Red
exit $buildExitCode
