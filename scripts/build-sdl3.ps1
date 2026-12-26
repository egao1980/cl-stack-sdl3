# Build the SDL3 shared library from source into lib/windows-amd64/.
# Requires: Visual Studio Build Tools (MSVC x64), cmake, tar.
# Usage: .\scripts\build-sdl3.ps1
# Env: DEST_DIR (optional)
#
# One source archive is fetched, the release archive of the official upstream
# repository, and it is checked against a pinned size and SHA-256 before it is
# unpacked. Nothing else is downloaded and no prebuilt binary is taken. To move
# to another release change the version, the size and the hash together, and
# drop from patches/ what that release already has.
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$SdlVersion = "3.4.22"
$SdlBytes = 15668511
$SdlSha256 = "60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427"
$Os = "windows"
$Arch = "amd64"
$Out = if ($env:DEST_DIR) { $env:DEST_DIR } else { Join-Path $Root "lib\$Os-$Arch" }
$Build = Join-Path $Root "build\sdl3-$SdlVersion-$Os-$Arch"
$SdlTgz = Join-Path $Root "build\SDL3-$SdlVersion.tar.gz"
$SdlUrl = "https://github.com/libsdl-org/SDL/releases/download/release-$SdlVersion/SDL3-$SdlVersion.tar.gz"

New-Item -ItemType Directory -Force -Path (Join-Path $Root "build") | Out-Null

function Get-Pinned([string]$Url, [string]$File, [long]$Bytes, [string]$Sha256) {
  if (-not (Test-Path $File)) {
    Write-Host "==> download $Url"
    Invoke-WebRequest -Uri $Url -OutFile $File
  }
  $size = (Get-Item $File).Length
  $got = (Get-FileHash -Path $File -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($size -ne $Bytes -or $got -ne $Sha256) {
    Remove-Item -Force $File
    throw "size or SHA-256 mismatch for $Url`n  expected $Bytes bytes $Sha256`n  got      $size bytes $got`nThe file was deleted; nothing was unpacked."
  }
  Write-Host "==> sha256 ok: $(Split-Path -Leaf $File) ($size bytes)"
}

Get-Pinned $SdlUrl $SdlTgz $SdlBytes $SdlSha256

if (Test-Path $Build) { Remove-Item -Recurse -Force $Build }
$Src = Join-Path $Build "src"
New-Item -ItemType Directory -Force -Path $Src | Out-Null
# Windows' own bsdtar: a GNU tar earlier on PATH reads "D:" as a remote host.
$tar = Join-Path $env:SystemRoot "System32\tar.exe"
if (-not (Test-Path $tar)) { $tar = "tar" }
& $tar -xzf $SdlTgz -C $Src --strip-components=1
if ($LASTEXITCODE -ne 0) { throw "tar failed: $SdlTgz" }

# patches/*.patch: upstream commits that no release has yet. The ceiling keeps
# git from taking the source tree for a part of this checkout: it would then
# skip every file and still report success.
$env:GIT_CEILING_DIRECTORIES = $Build
foreach ($patch in @(Get-ChildItem (Join-Path $Root "patches") -Filter *.patch | Sort-Object Name)) {
  Write-Host "==> patch $($patch.Name)"
  git -C $Src apply --verbose $patch.FullName
  if ($LASTEXITCODE -ne 0) { throw "patch failed: $($patch.Name)" }
}
Remove-Item Env:GIT_CEILING_DIRECTORIES
if (-not (Select-String -Quiet -SimpleMatch 'CloseHandle(s_HotplugEvent)' (Join-Path $Src "src\core\windows\SDL_hid.c"))) {
  throw "the source has no CloseHandle(s_HotplugEvent): the patch did not reach it"
}

# MSVC x64 environment. Without it cmake may pick another compiler on PATH
# (a MinGW gcc), whose DLL needs libgcc DLLs at run time.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
  $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationPath
  if ($vsPath) {
    $devCmd = Join-Path $vsPath "Common7\Tools\VsDevCmd.bat"
    if (Test-Path $devCmd) {
      Write-Host "==> enter VS x64 env via VsDevCmd.bat ($vsPath)"
      cmd /c "`"$devCmd`" -arch=amd64 -host_arch=amd64 && set" | ForEach-Object {
        if ($_ -match '^(.*?)=(.*)$') { Set-Item -Path "env:$($matches[1])" -Value $matches[2] }
      }
    }
  }
}

if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) { throw "cmake not found" }
if (-not (Get-Command cl -ErrorAction SilentlyContinue)) { throw "cl.exe (MSVC) not found: install the Visual Studio Build Tools C++ workload" }

$Prefix = Join-Path $Build "prefix"
$CmakeBuild = Join-Path $Build "build"

$generator = @()
if (Get-Command ninja -ErrorAction SilentlyContinue) {
  $generator = @("-G", "Ninja", "-DCMAKE_C_COMPILER=cl", "-DCMAKE_CXX_COMPILER=cl")
} else {
  $generator = @("-A", "x64")
  $env:CL = "/MP $($env:CL)"
}

Write-Host "==> cmake/build SDL $SdlVersion -> $Out"
# One shared library, Release. Static C runtime: the DLL then needs no
# vcruntime140 DLL, which a clean Windows does not have. No static library, no
# test library, no tests, no examples; nothing is installed outside the build
# directory.
cmake -S $Src -B $CmakeBuild @generator `
  -DCMAKE_BUILD_TYPE=Release `
  -DCMAKE_INSTALL_PREFIX="$Prefix" `
  -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded `
  -DSDL_FORCE_STATIC_VCRT=ON `
  -DSDL_SHARED=ON `
  -DSDL_STATIC=OFF `
  -DSDL_TEST_LIBRARY=OFF `
  -DSDL_TESTS=OFF `
  -DSDL_EXAMPLES=OFF `
  -DSDL_INSTALL_DOCS=OFF
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }
$cache = Get-Content (Join-Path $CmakeBuild "CMakeCache.txt")
$cc = ($cache | Select-String '^CMAKE_C_COMPILER:' | Select-Object -First 1).Line
Write-Host "==> $cc"
if ($cc -notmatch '(?i)[\\/=]cl(\.exe)?$') { throw "not the MSVC compiler: $cc" }
cmake --build $CmakeBuild --config Release -j
if ($LASTEXITCODE -ne 0) { throw "cmake build failed" }
cmake --install $CmakeBuild --config Release
if ($LASTEXITCODE -ne 0) { throw "cmake install failed" }

Write-Host "==> stage DLL into $Out"
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$dll = Join-Path $Prefix "bin\SDL3.dll"
if (-not (Test-Path $dll)) {
  Get-ChildItem -Recurse $Prefix -Filter *.dll -ErrorAction SilentlyContinue | Format-Table FullName
  throw "SDL3.dll not found under $Prefix"
}
Copy-Item $dll (Join-Path $Out "SDL3.dll") -Force

# The headers the binding is generated from are the ones of this build.
$inc = Join-Path $Prefix "include\SDL3"
if (-not (Test-Path (Join-Path $inc "SDL.h"))) { throw "SDL3 headers not found under $Prefix" }
Write-Host "==> headers: $inc"

# The DLL must stand alone: report what it imports, refuse a dynamic C runtime.
if (Get-Command dumpbin -ErrorAction SilentlyContinue) {
  $deps = @(& dumpbin /nologo /dependents (Join-Path $Out "SDL3.dll") | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '(?i)\.dll$' -and $_ -notmatch '(?i)^Dump of file' })
  Write-Host "==> imports: $($deps -join ', ')"
  $bad = @($deps | Where-Object { $_ -match '(?i)^(vcruntime|msvcp|vcomp|concrt|ucrtbase|api-ms-win-crt|libstdc|libgcc|libwinpthread)' })
  if ($bad.Count) { throw "SDL3.dll needs runtime DLLs a clean Windows lacks: $($bad -join ', ')" }
}

Write-Host "==> staged:"
Get-ChildItem $Out | Format-Table Name, Length
Write-Host "OK: SDL $SdlVersion -> $Os/$Arch"
