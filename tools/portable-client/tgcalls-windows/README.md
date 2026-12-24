# Windows tgcalls build

From an x64 Windows developer shell with PowerShell 7.3+, Git, Python 3, tar,
Visual Studio 2022 C++ tools (including ARM64 for cross-compilation) and the
Windows SDK, run the following from the repository root.

```powershell
pwsh -NoProfile -File tools/portable-client/tgcalls-windows/build.ps1 -Root C:\rtc -Architecture both
```

Choose a new short directory on each run. The script keeps sources and output
there for inspection. Use `-Architecture x64` or `-Architecture arm64` to build
only one architecture. Only the x64 build runs the lifecycle executable.

The script fetches tg_owt at cb21243c395c3dc28642c19fb7e8d8fd6f01acae
and tgcalls at 15d8b7405754b39d4165f87ed31a3039f1e770a7. It prints the
depot_tools revision, uses gclient for WebRTC dependencies and requests
release, non-component GN builds with symbol_level=0, tests, examples and
WebRTC tools disabled. The standalone build sets USE_RNNOISE=0 to use
the upstream path without an external RNNoise library. Chromium warnings
remain visible but are non-fatal for tgcalls and its consumers. These targets
use /EHsc because tgcalls handles exceptions when parsing ICE candidates. The Windows CRT
exposes M_PI for FakeVideoTrackSource via _USE_MATH_DEFINES and cmath. The GN toolchain uses the local Visual Studio SDK
and libraries. Inspect the printed GN outputs under src/out/windows-<arch>
for the static libraries. Elapsed time includes dependency downloads.

Use Windows SDK 10.0.28000.0 or 10.0.26100.0 with libraries for each
requested architecture. The build prefers 28000. When only 26100 is
available it updates both SDK_VERSION constants in the temporary Chromium
build tree and uses the SDK’s WDK_NTDDI_VERSION for the Windows API level before running hooks. It leaves the checkout and installed SDKs
unchanged.

The temporary WebRTC root BUILD.gn grants access to the static webrtc
target to tgcalls, its lifecycle test and the call engine DLL.
It includes the built-in video encoder and decoder factories used by the
tgcalls desktop adapter in webrtc.lib. The script stops if either expected
entry is absent or ambiguous.

When packages/TelegramCallsCore/Sources/CCallEngine is present, the build
also compiles call_engine.cpp, call_audio.cpp and call_video.cpp with
CALL_ENGINE_BUILD. It checks the DLL export names with dumpbin and places
call_engine.dll and call_engine.lib in the same architecture-specific
folder. Point CLIENT_CALLS_LIBRARY at that folder, for example
`C:\rtc\engine-x64`. Keep the DLL beside the client executable at runtime.
A checkout without CCallEngine produces only the static libraries and
lifecycle test. An incomplete CCallEngine directory fails the build.
