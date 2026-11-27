#Requires -Version 5.1
<#
.SYNOPSIS
    Check (and optionally install) everything needed to build the ULP firmware.

.DESCRIPTION
    Required tools: Python 3, CMake >= 3.22, Ninja and the Espressif
    riscv32-esp-elf toolchain.

    Without arguments the script only reports what is present:

        setup.bat

    With -Install the missing pieces are downloaded into <repo>/.tools.  Nothing
    outside the checkout is modified and no administrator rights are needed.
    build.ps1 then adds .tools\cmake\bin and .tools\ninja to PATH automatically
    and cmake/toolchain.cmake looks for the toolchain in .tools first.

        setup.bat -Install
        setup.bat -Install -SkipToolchain     (only cmake / ninja)
        setup.bat -ToolchainRoot D:\tools\riscv32-esp-elf
        setup.bat -ToolchainBin  D:\tools\riscv32-esp-elf\esp-15.2.0_20251204\riscv32-esp-elf\bin

    Portability: no absolute path of any particular machine is hardcoded.  The
    tools are looked up, in this order, in

        -ToolchainBin / -ToolchainRoot        (explicit, highest priority)
        <repo>/.tools                         (installed by this script)
        <repo>/riscv32-esp-elf                (optional project-local link)
        PATH                                  (riscv32-esp-elf-gcc on PATH)
        $env:IDF_TOOLS_PATH/tools/riscv32-esp-elf
        $HOME/.espressif/tools/riscv32-esp-elf   (ESP-IDF default on POSIX)

    None of them is required: whichever is found first wins, and if none exists
    that single tool is reported as missing.

    The download size is printed before anything is fetched; use -Confirm:$false
    to make the installation non-interactive (CI).

.EXAMPLE
    .\setup.bat -Install -GithubAssets https://dl.espressif.cn/github_assets
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$Install,
    [switch]$Force,
    [switch]$SkipToolchain,
    [string]$ToolsDir = '',
    # explicit toolchain locations (dir that contains riscv32-esp-elf-gcc.exe,
    # or a dir that contains <version>/riscv32-esp-elf/bin)
    [string]$ToolchainBin = '',
    [string]$ToolchainRoot = '',
    # GitHub asset mirror for the toolchain, e.g. https://dl.espressif.cn/github_assets
    [string]$GithubAssets = '',
    [string]$ToolchainVersion = 'esp-15.2.0_20251204'
)

$ErrorActionPreference = 'Stop'

# --- pinned downloads --------------------------------------------------------
# URLs / hashes taken from ESP-IDF tools.json, so they match what IDF installs.
$CMAKE = @{
    Version = '4.0.3'
    Url     = 'https://github.com/Kitware/CMake/releases/download/v4.0.3/cmake-4.0.3-windows-x86_64.zip'
    Sha256  = 'b59a31dfbfa376a4aaea9ff560ff2b29f78ee5f9fb15447fc71ae7bf9fea9379'
    Size    = 47717299
}
$NINJA = @{
    Version = '1.12.1'
    Url     = 'https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-win.zip'
    Sha256  = 'f550fec705b6d6ff58f2db3c374c2277a37691678d6aba463adcbb129108467a'
    Size    = 275425
}
$TOOLCHAIN = @{
    Url    = 'https://github.com/espressif/crosstool-NG/releases/download/{0}/riscv32-esp-elf-{0}-x86_64-w64-mingw32.zip'
    Sha256 = @{
        'esp-15.2.0_20251204' = 'c61488aa15f49146aae918267110f775a52c3cef3844cbf261f475ef97523c3d'
    }
    Size   = 963974138
}
$MIN_CMAKE = [version]'3.22.0'

# --- paths -------------------------------------------------------------------
$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }
$root = [System.IO.Path]::GetFullPath((Join-Path $scriptDir '..'))
if (-not $ToolsDir) { $ToolsDir = Join-Path $root '.tools' }
$ToolsDir = [System.IO.Path]::GetFullPath($ToolsDir)

function Write-Section([string]$Text) {
    Write-Host ''
    Write-Host "==> $Text" -ForegroundColor Cyan
}

function Write-Note([string]$Text) { Write-Host "    $Text" -ForegroundColor DarkGray }

function Format-Size([long]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

# --- helpers -----------------------------------------------------------------
function Get-RemoteFile([string]$Url, [string]$Destination) {
    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Note "curl $Url"
        & $curl.Source -L --fail --retry 3 --retry-delay 2 -C - -o $Destination $Url
        if ($LASTEXITCODE -ne 0) {
            # a resumed download on a complete file returns 416: retry from scratch
            & $curl.Source -L --fail --retry 3 --retry-delay 2 -o $Destination $Url
            if ($LASTEXITCODE -ne 0) { throw "download failed: $Url" }
        }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
    }
    if (-not (Test-Path $Destination)) { throw "download failed: $Url" }
}

function Get-Sha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
}

function Assert-Sha256([string]$Path, [string]$Expected) {
    if (-not $Expected) {
        Write-Host "    warning: no sha256 pinned for this download, skipping check" -ForegroundColor Yellow
        return
    }
    $actual = Get-Sha256 $Path
    if ($actual -ne $Expected.ToLower()) {
        throw ("sha256 mismatch for {0}`n  expected {1}`n  actual   {2}" -f $Path, $Expected, $actual)
    }
}

function Expand-ZipArchive([string]$Archive, [string]$Destination) {
    if (-not (Test-Path $Destination)) { New-Item -ItemType Directory -Force -Path $Destination | Out-Null }
    $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
    if ($tar) {
        & $tar.Source -xf $Archive -C $Destination
        if ($LASTEXITCODE -ne 0) { throw "extract failed: $Archive" }
    } else {
        Expand-Archive -LiteralPath $Archive -DestinationPath $Destination -Force
    }
}

function Remove-DirOrLink([string]$Path) {
    # never delete through a junction/symlink: remove the link itself
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        [System.IO.Directory]::Delete($Path, $false)
    } else {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
}

function Test-FreeSpace([string]$Path, [long]$Required) {
    $drive = (Get-Item -LiteralPath $Path).PSDrive
    if (-not $drive) { return }
    if ($drive.Free -lt $Required) {
        throw ("not enough space on {0}: need {1}, free {2}" -f
               $drive.Name, (Format-Size $Required), (Format-Size $drive.Free))
    }
}

# --- discovery ---------------------------------------------------------------
function Get-ToolchainRoots {
    $roots = @()
    if ($ToolchainRoot) { $roots += [System.IO.Path]::GetFullPath($ToolchainRoot) }
    $roots += (Join-Path $ToolsDir 'riscv32-esp-elf')
    $roots += (Join-Path $root 'riscv32-esp-elf')
    if ($env:IDF_TOOLS_PATH) { $roots += (Join-Path $env:IDF_TOOLS_PATH 'tools\riscv32-esp-elf') }
    if ($env:HOME) { $roots += (Join-Path $env:HOME '.espressif/tools/riscv32-esp-elf') }
    if ($env:USERPROFILE) { $roots += (Join-Path $env:USERPROFILE '.espressif/tools/riscv32-esp-elf') }
    return $roots
}

function Find-Cmake {
    $local = Join-Path $ToolsDir 'cmake\bin\cmake.exe'
    if (Test-Path $local) { return $local }
    $cmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return ''
}

function Get-CmakeVersion([string]$Exe) {
    if (-not $Exe) { return $null }
    $line = (& $Exe --version 2>$null | Select-Object -First 1)
    if ($line -match '([0-9]+\.[0-9]+\.[0-9]+)') { return [version]$Matches[1] }
    return $null
}

function Find-Ninja {
    $local = Join-Path $ToolsDir 'ninja\ninja.exe'
    if (Test-Path $local) { return $local }
    $cmd = Get-Command ninja -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return ''
}

function Find-Python {
    foreach ($name in 'python', 'python3') {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    return ''
}

function Get-ToolchainCandidates {
    $exeName = 'riscv32-esp-elf-gcc.exe'
    $candidates = @()

    # 1. explicit -ToolchainBin
    if ($ToolchainBin) { $candidates += (Join-Path $ToolchainBin $exeName) }

    # 2. <root>/<version>/riscv32-esp-elf/bin
    foreach ($base in (Get-ToolchainRoots)) {
        if (-not $base) { continue }
        $candidates += (Join-Path $base (Join-Path $ToolchainVersion ('riscv32-esp-elf\bin\' + $exeName)))
    }

    # 3. any other installed generation below those roots, newest first
    foreach ($base in (Get-ToolchainRoots)) {
        if (-not $base -or -not (Test-Path $base)) { continue }
        Get-ChildItem -Path $base -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { $candidates += (Join-Path $_.FullName ('riscv32-esp-elf\bin\' + $exeName)) }
    }

    # 4. PATH
    $cmd = Get-Command 'riscv32-esp-elf-gcc' -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }

    return @($candidates | Where-Object { $_ } | Select-Object -Unique)
}

function Test-Toolchain([string]$Gcc) {
    # Compiling a trivial file also proves that the assembler can be started; a
    # partially copied toolchain fails here with "cannot execute 'as'".
    $probeDir = $ToolsDir
    if (-not (Test-Path $probeDir)) { $probeDir = $env:TEMP }
    if (-not $probeDir) { $probeDir = (Get-Location).Path }
    $source = Join-Path $probeDir ('ulp-tc-probe-{0}.c' -f [guid]::NewGuid().ToString('N'))
    $object = $source + '.o'
    try {
        Set-Content -LiteralPath $source -Value 'int ulp_toolchain_probe(void) { return 0; }' -Encoding ASCII
        & $Gcc -c -o $object $source 2>$null | Out-Null
        return (($LASTEXITCODE -eq 0) -and (Test-Path $object))
    } catch {
        return $false
    } finally {
        Remove-Item -LiteralPath $source -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $object -Force -ErrorAction SilentlyContinue
    }
}

function Find-Toolchain {
    # returns @{ Path = <gcc or ''>; Works = <bool> }
    $first = ''
    foreach ($candidate in (Get-ToolchainCandidates)) {
        if (-not (Test-Path $candidate)) { continue }
        if (-not $first) { $first = $candidate }
        if (Test-Toolchain $candidate) { return @{ Path = $candidate; Works = $true } }
    }
    if ($first) { return @{ Path = $first; Works = $false } }
    return @{ Path = ''; Works = $false }
}

# --- report ------------------------------------------------------------------
function Show-Status {
    Write-Section 'tool status'

    $rows = @()

    $python = Find-Python
    if ($python) {
        $version = (& $python --version 2>&1 | Select-Object -First 1)
        $rows += [pscustomobject]@{ Tool = 'python'; Status = 'OK'; Detail = "$version ($python)" }
    } else {
        $rows += [pscustomobject]@{ Tool = 'python'; Status = 'MISSING'; Detail = 'needed by esp32ulp_mapgen.py' }
    }

    $cmake = Find-Cmake
    $cmakeVersion = Get-CmakeVersion $cmake
    if (-not $cmake) {
        $rows += [pscustomobject]@{ Tool = 'cmake'; Status = 'MISSING'; Detail = ">= $MIN_CMAKE required" }
    } elseif ($cmakeVersion -lt $MIN_CMAKE) {
        $rows += [pscustomobject]@{ Tool = 'cmake'; Status = 'OUTDATED'; Detail = "$cmakeVersion < $MIN_CMAKE ($cmake)" }
    } else {
        $rows += [pscustomobject]@{ Tool = 'cmake'; Status = 'OK'; Detail = "$cmakeVersion ($cmake)" }
    }

    $ninja = Find-Ninja
    if ($ninja) {
        $version = (& $ninja --version 2>$null | Select-Object -First 1)
        $rows += [pscustomobject]@{ Tool = 'ninja'; Status = 'OK'; Detail = "$version ($ninja)" }
    } else {
        $rows += [pscustomobject]@{ Tool = 'ninja'; Status = 'MISSING'; Detail = 'required by the CMake generator' }
    }

    $toolchain = Find-Toolchain
    if ($toolchain.Works) {
        $rows += [pscustomobject]@{ Tool = 'toolchain'; Status = 'OK'; Detail = $toolchain.Path }
    } elseif ($toolchain.Path) {
        $rows += [pscustomobject]@{ Tool = 'toolchain'; Status = 'BROKEN'; Detail = "$($toolchain.Path) - cannot compile a test file (incomplete installation?)" }
    } else {
        $rows += [pscustomobject]@{ Tool = 'toolchain'; Status = 'MISSING'; Detail = "$ToolchainVersion (riscv32-esp-elf)" }
    }

    $rows | Format-Table -AutoSize | Out-String | Write-Host

    $missing = @($rows | Where-Object { $_.Status -ne 'OK' })
    if ($missing.Count -gt 0) {
        Write-Host 'Some tools are missing:' -ForegroundColor Yellow
        foreach ($row in $missing) {
            Write-Host ("  - {0,-10} {1}" -f $row.Tool, $row.Detail) -ForegroundColor Yellow
        }
        if ($missing | Where-Object { $_.Tool -eq 'python' }) {
            Write-Host '  python: install Python 3 and re-open the shell (winget install Python.Python.3.12)' -ForegroundColor Yellow
        }
        if ($missing | Where-Object { $_.Tool -eq 'toolchain' }) {
            Write-Host '  toolchain: if it is already installed somewhere, use -ToolchainRoot <dir>' -ForegroundColor Yellow
            Write-Host '             or -ToolchainBin <dir with riscv32-esp-elf-gcc.exe>, or put it on PATH' -ForegroundColor Yellow
            Write-Host '             (an incomplete copy cannot start the assembler - remove it or install to .tools)' -ForegroundColor Yellow
        }
        if (-not $Install) {
            Write-Section 'next step'
            Write-Host '  setup.bat -Install        download the missing tools into .tools\' -ForegroundColor Green
            Write-Note '(add -SkipToolchain to skip the ~900 MB RISC-V toolchain download)'
        }
    } else {
        Write-Host 'All tools found - ready to build (build.bat).' -ForegroundColor Green
    }
    return $missing
}

# --- installation ------------------------------------------------------------
function Install-CMake {
    $target = Join-Path $ToolsDir 'cmake'
    Write-Section "installing CMake $($CMAKE.Version)"
    Write-Note ("download {0}" -f (Format-Size $CMAKE.Size))
    $archive = Join-Path $ToolsDir 'downloads\cmake.zip'
    Get-RemoteFile $CMAKE.Url $archive
    Assert-Sha256 $archive $CMAKE.Sha256

    $temp = Join-Path $ToolsDir 'downloads\cmake-extract'
    Remove-DirOrLink $temp
    Expand-ZipArchive $archive $temp

    $exe = Get-ChildItem -Path $temp -Recurse -Filter cmake.exe -File |
           Where-Object { $_.Directory.Name -eq 'bin' } | Select-Object -First 1
    if (-not $exe) { throw 'cmake.exe not found in the downloaded archive' }
    $source = $exe.Directory.Parent.FullName

    Remove-DirOrLink $target
    Move-Item -LiteralPath $source -Destination $target
    Remove-DirOrLink $temp
    Remove-Item -Force $archive -ErrorAction SilentlyContinue
    Write-Host ("  installed: {0}" -f (Join-Path $target 'bin\cmake.exe')) -ForegroundColor Green
}

function Install-Ninja {
    $target = Join-Path $ToolsDir 'ninja'
    Write-Section "installing Ninja $($NINJA.Version)"
    $archive = Join-Path $ToolsDir 'downloads\ninja.zip'
    Get-RemoteFile $NINJA.Url $archive
    Assert-Sha256 $archive $NINJA.Sha256

    $temp = Join-Path $ToolsDir 'downloads\ninja-extract'
    Remove-DirOrLink $temp
    Expand-ZipArchive $archive $temp
    $exe = Get-ChildItem -Path $temp -Recurse -Filter ninja.exe -File | Select-Object -First 1
    if (-not $exe) { throw 'ninja.exe not found in the downloaded archive' }

    if (-not (Test-Path $target)) { New-Item -ItemType Directory -Force -Path $target | Out-Null }
    Copy-Item -LiteralPath $exe.FullName -Destination (Join-Path $target 'ninja.exe') -Force
    Remove-DirOrLink $temp
    Remove-Item -Force $archive -ErrorAction SilentlyContinue
    Write-Host ("  installed: {0}" -f (Join-Path $target 'ninja.exe')) -ForegroundColor Green
}

function Install-Toolchain {
    $url = ($TOOLCHAIN.Url -f $ToolchainVersion)
    if ($GithubAssets) { $url = $url.Replace('https://github.com/', $GithubAssets.TrimEnd('/') + '/') }
    $sha = $TOOLCHAIN.Sha256[$ToolchainVersion]

    Write-Section "installing riscv32-esp-elf $ToolchainVersion"
    Write-Note ("download {0} from {1}" -f (Format-Size $TOOLCHAIN.Size), $url)
    Write-Note 'the archive is extracted to .tools\riscv32-esp-elf and removed afterwards'

    $downloads = Join-Path $ToolsDir 'downloads'
    if (-not (Test-Path $downloads)) { New-Item -ItemType Directory -Force -Path $downloads | Out-Null }
    Test-FreeSpace $downloads ([long]($TOOLCHAIN.Size * 3))

    $archive = Join-Path $downloads ('riscv32-esp-elf-{0}.zip' -f $ToolchainVersion)
    Get-RemoteFile $url $archive
    Assert-Sha256 $archive $sha

    $temp = Join-Path $downloads 'toolchain-extract'
    Remove-DirOrLink $temp
    Expand-ZipArchive $archive $temp

    $inner = Join-Path $temp 'riscv32-esp-elf'
    if (-not (Test-Path $inner)) {
        $gcc = Get-ChildItem -Path $temp -Recurse -Filter 'riscv32-esp-elf-gcc.exe' -File | Select-Object -First 1
        if (-not $gcc) { throw 'the archive does not contain riscv32-esp-elf-gcc.exe' }
        $inner = $gcc.Directory.Parent.Parent.FullName
    }

    $target = Join-Path $ToolsDir ('riscv32-esp-elf\{0}' -f $ToolchainVersion)
    if (-not (Test-Path $target)) { New-Item -ItemType Directory -Force -Path $target | Out-Null }
    $destination = Join-Path $target 'riscv32-esp-elf'
    Remove-DirOrLink $destination
    Move-Item -LiteralPath $inner -Destination $destination

    Remove-DirOrLink $temp
    Remove-Item -Force $archive -ErrorAction SilentlyContinue
    Write-Host ("  installed: {0}" -f (Join-Path $destination 'bin\riscv32-esp-elf-gcc.exe')) -ForegroundColor Green
}

# --- main --------------------------------------------------------------------
Write-Host ''
Write-Host 'ULP build dependency check' -ForegroundColor Cyan
Write-Note ("project : {0}" -f $root)
Write-Note ("tools   : {0}" -f $ToolsDir)

$missing = Show-Status

if (-not $Install) {
    if ($missing.Count -gt 0) { exit 1 }
    exit 0
}

if (-not (Test-Path $ToolsDir)) { New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null }

$needCmake = @($missing | Where-Object { $_.Tool -eq 'cmake' }).Count -gt 0
$needNinja = @($missing | Where-Object { $_.Tool -eq 'ninja' }).Count -gt 0
$needToolchain = @($missing | Where-Object { $_.Tool -eq 'toolchain' }).Count -gt 0

if ($needCmake -and $PSCmdlet.ShouldProcess('CMake ' + $CMAKE.Version, 'download')) {
    Install-CMake
}
if ($needNinja -and $PSCmdlet.ShouldProcess('Ninja ' + $NINJA.Version, 'download')) {
    Install-Ninja
}
if ($needToolchain -and -not $SkipToolchain -and
    $PSCmdlet.ShouldProcess("riscv32-esp-elf $ToolchainVersion", 'download')) {
    Install-Toolchain
}

Write-Host ''
$stillMissing = @(Show-Status)

if ($stillMissing | Where-Object { $_.Tool -eq 'python' }) {
    Write-Host 'Python 3 has to be installed manually.' -ForegroundColor Yellow
}
if (@($stillMissing | Where-Object { $_.Tool -ne 'python' }).Count -gt 0) {
    Write-Host 'Some tools could not be installed, see the messages above.' -ForegroundColor Red
    exit 1
}
if ($stillMissing.Count -gt 0) { exit 1 }

Write-Host ''
Write-Host 'Done. Build with:  build.bat' -ForegroundColor Green
exit 0
