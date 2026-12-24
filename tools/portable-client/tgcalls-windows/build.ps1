# Requires PowerShell 7.3+ and a native Windows x64 developer machine.
#Requires -Version 7.3
[CmdletBinding()]
param(
    [string] $Root = 'C:\rtc',
    [ValidateSet('x64','arm64','both')] [string] $Architecture = 'both'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$IsWindows) { throw 'This build requires Windows.' }
$Root = [IO.Path]::GetFullPath($Root)
if ($Root -notmatch '^[A-Za-z]:\\[a-zA-Z0-9_-]+$') { throw 'Use a short drive-root path such as C:\rtc.' }
$Root = $Root.Replace('\','/')
$targets = if ($Architecture -eq 'both') { 'x64','arm64' } else { $Architecture }
$saved = @{}
foreach ($key in 'PATH','DEPOT_TOOLS_WIN_TOOLCHAIN','DEPOT_TOOLS_UPDATE','GIT_CONFIG_COUNT','GIT_CONFIG_KEY_0','GIT_CONFIG_VALUE_0') {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
}
$timer = [Diagnostics.Stopwatch]::StartNew()
New-Item -ItemType Directory $Root | Out-Null
Push-Location $Root
try {
$env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
$env:DEPOT_TOOLS_UPDATE = '0'
$env:GIT_CONFIG_COUNT = '1'
$env:GIT_CONFIG_KEY_0 = 'core.longpaths'
$env:GIT_CONFIG_VALUE_0 = 'true'
git clone --depth 1 https://chromium.googlesource.com/chromium/tools/depot_tools.git depot_tools
& "$Root/depot_tools/bootstrap/win_tools.bat"
Get-Item $Root/depot_tools/python3_bin_reldir.txt
$env:PATH = "$Root/depot_tools;$env:PATH"
git init owt
git -C owt remote add origin https://github.com/macosswift/tg_owt.git
git -C owt fetch --depth 1 origin cb21243c395c3dc28642c19fb7e8d8fd6f01acae
git -C owt archive --format=tar --output=$Root/webrtc.tar FETCH_HEAD src
New-Item -ItemType Directory seed | Out-Null
tar -xf webrtc.tar --strip-components=1 -C seed
git -C seed init
git -C seed -c core.autocrlf=false add -f -A
git -C seed -c user.name='CI' -c user.email='ci@users.noreply.github.com' commit -qm 'Materialize pinned WebRTC subtree'
git -C depot_tools rev-parse HEAD
git -C owt rev-parse FETCH_HEAD

Set-Location $Root
git clone --no-hardlinks $Root/seed src
@"
solutions = [{
    "name": "src",
    "url": "$Root/seed",
    "deps_file": "DEPS",
    "managed": False,
    "custom_deps": {},
    "custom_vars": {"checkout_configuration": "minimal"},
}]
"@ | Set-Content -Encoding ascii .gclient
gclient.bat sync --no-history --nohooks --jobs=8
# The pinned Chromium scripts both select the SDK independently of GN args.
$kits = (Get-ItemProperty 'HKLM:/SOFTWARE/Microsoft/Windows Kits/Installed Roots').KitsRoot10
$sdk = foreach ($version in '10.0.28000.0','10.0.26100.0') {
    if (!(Test-Path "$kits/Include/$version/um/Windows.h")) { continue }
    $missing = $targets | Where-Object { !(Test-Path "$kits/Lib/$version/um/$_/kernel32.lib") }
    if (!$missing) { $version; break }
}
if (!$sdk) { throw "Install Windows SDK 28000 or 26100 with libraries for $targets." }
Write-Host "Windows SDK: $sdk"
if ($sdk -ne '10.0.28000.0') {
    # Chromium pins the API level separately from the SDK toolchain path.
    $header = Get-Content "$kits/Include/$sdk/shared/sdkddkver.h" -Raw
    if ($header -notmatch '(?m)^\s*#\s*define\s+WDK_NTDDI_VERSION\s+') {
        throw 'Missing SDK API version in sdkddkver.h'
    }
    $winConfig = Join-Path $Root 'src/build/config/win/BUILD.gn'
    $config = [IO.File]::ReadAllText($winConfig)
    $api = 'NTDDI_VERSION=NTDDI_WIN11_BR'
    if (!$config.Contains($api)) { throw 'Unexpected Chromium NTDDI_VERSION' }
    [IO.File]::WriteAllText($winConfig, $config.Replace($api, 'NTDDI_VERSION=WDK_NTDDI_VERSION'))
    foreach ($file in 'src/build/vs_toolchain.py','src/build/toolchain/win/setup_toolchain.py') {
        $path = Join-Path $Root $file
        $code = [IO.File]::ReadAllText($path)
        $pin = "SDK_VERSION = '10.0.28000.0'"
        if (!$code.Contains($pin)) { throw "Unexpected SDK pin in $file" }
        [IO.File]::WriteAllText($path, $code.Replace($pin, "SDK_VERSION = '$sdk'"))
    }
}
gclient.bat runhooks

Set-Location $Root
git init calls
git -C calls remote add origin https://github.com/TelegramMessenger/tgcalls.git
git -C calls fetch --depth 1 origin 15d8b7405754b39d4165f87ed31a3039f1e770a7
git -C calls archive --format=tar --output=$Root/calls.tar FETCH_HEAD tgcalls
$target = "$Root/src/tgcalls-windows"
New-Item -ItemType Directory $target | Out-Null
tar -xf calls.tar -C $target
Copy-Item "$PSScriptRoot/BUILD.gn", "$PSScriptRoot/call-lifecycle.cpp" -Destination $target
$engine = "$PSScriptRoot/../../../packages/TelegramCallsCore/Sources/CCallEngine"
$hasEngine = Test-Path -LiteralPath $engine -PathType Container
if ($hasEngine) {
    foreach ($file in 'call_engine.cpp','call_audio.cpp','call_video.cpp','include/call_engine.h') {
        if (!(Test-Path "$engine/$file" -PathType Leaf)) { throw "Missing CCallEngine/$file" }
    }
    Copy-Item $engine -Destination "$target/CCallEngine" -Recurse -Exclude darwin
} else {
    Write-Warning 'No CCallEngine sources in this checkout. Only building the static libraries and lifecycle test.'
}
$rootBuild = Join-Path $Root 'src/BUILD.gn'
$graph = [IO.File]::ReadAllText($rootBuild)
$anchor = '"//:webrtc_lib_link_test",'
if ($graph.IndexOf($anchor) -lt 0 -or $graph.IndexOf($anchor) -ne $graph.LastIndexOf($anchor)) {
    throw 'Unexpected WebRTC static library visibility list'
}
$consumers = @'
"//:webrtc_lib_link_test",
      "//tgcalls-windows:call_engine",
      "//tgcalls-windows:tgcalls",
      "//tgcalls-windows:tgcalls_lifecycle_smoke",
'@
$graph = $graph.Replace($anchor, $consumers)
$video = '"api/video_codecs:video_decoder_factory_template",'
if ($graph.IndexOf($video) -lt 0 -or $graph.IndexOf($video) -ne $graph.LastIndexOf($video)) {
    throw 'Unexpected WebRTC video factory dependency list'
}
$factories = @'
"api/video_codecs:builtin_video_decoder_factory",
      "api/video_codecs:builtin_video_encoder_factory",
      "api/video_codecs:video_decoder_factory_template",
'@
[IO.File]::WriteAllText($rootBuild, $graph.Replace($video, $factories))
@'
group("tgcalls_windows") {
  deps = [ "//tgcalls-windows:tgcalls_lifecycle_smoke" ]
  if (path_exists("//tgcalls-windows/CCallEngine/include/call_engine.h")) {
    deps += [ "//tgcalls-windows:call_engine" ]
  }
}
'@ | Add-Content -Encoding ascii $Root/src/BUILD.gn

Set-Location $Root/src
foreach ($arch in $targets) {
  $out = "out/windows-$arch"
  New-Item -ItemType Directory $out -Force | Out-Null
  @"
target_os = "win"
target_cpu = "$arch"
is_debug = false
is_component_build = false
rtc_include_tests = false
rtc_build_examples = false
rtc_build_tools = false
symbol_level = 0
"@ | Set-Content -Encoding ascii "$out/args.gn"
  & ./buildtools/win/gn.exe gen $out
  & ./buildtools/win/gn.exe desc $out //:webrtc outputs
  & ./buildtools/win/gn.exe desc $out //tgcalls-windows:tgcalls outputs
}

if ($targets -contains 'x64') {
    Set-Location $Root/src
    autoninja.bat -C out/windows-x64 webrtc tgcalls_windows
    & ./out/windows-x64/tgcalls_lifecycle_smoke.exe
    Get-Item out/windows-x64/obj/webrtc.lib | Format-List Name,Length
}

if ($targets -contains 'arm64') {
    Set-Location $Root/src
    autoninja.bat -C out/windows-arm64 webrtc tgcalls_windows
}

if ($hasEngine) {
    $locator = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $dumpbin = & $locator -latest -products '*' -find 'VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe' | Select-Object -First 1
    if (!$dumpbin) { throw 'Cannot find dumpbin.exe to verify the call engine exports.' }
    foreach ($arch in $targets) {
        $out = "$Root/src/out/windows-$arch"
        $dll = Get-Item "$out/call_engine.dll"
        & $dumpbin /nologo /exports $dll.FullName | python "$PSScriptRoot/check_exports.py" "$engine/include/call_engine.h"
        $lib = Get-ChildItem "$out/call_engine.lib","$out/call_engine.dll.lib" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (!$lib) { throw "Missing call_engine import library on $arch" }
        $folder = New-Item -ItemType Directory "$Root/engine-$arch" -Force
        Copy-Item $dll.FullName $folder.FullName
        Copy-Item $lib.FullName "$folder/call_engine.lib"
        Write-Host "CLIENT_CALLS_LIBRARY=$folder"
    }
}

} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
    Pop-Location
    Write-Host "Elapsed: $($timer.Elapsed)"
}
