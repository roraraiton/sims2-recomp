# The Sims 2 for Android

An unofficial Android (arm64) port of the original Xbox version of *The Sims 2* (USA), made with the
[XboxXBE-Recomp](https://github.com/abilliontokens/XboxXBERecomp) SDK (branch `sims2-port-fixes`, vendored in `sdk/`).
The game's x86 code in `default.xbe` is statically recompiled to C++ on a PC, then built for Android together with the
SDK's portable runtime and this repo's host code. Drawing goes through Vulkan, and windowing, input and audio through
SDL3. No emulator is involved.

The game-specific host code comes from
[sims2-recomp](https://github.com/abilliontokens/sims2-recomp): the frame-step fix in `src/game/hooks.cpp`
(`sub_001C2400`), the push-buffer callback replacement in `src/game/d3d_callback.cpp`, and the title's settings and
identity in `src/common/game_info.cpp`. The Android host (SDL3 activity, touch controls, Vulkan renderer, launcher) is
the one from [PES5-Android](https://github.com/datfooldive/PES5-Android).

> [!NOTE]
> This project does not include any game assets. You must provide the files from your own legally acquired copy of the
> game to install or build.

## Status

Work in progress. The recompiled image is the USA retail Xbox release, SHA-1 `16f9e41ce26c315a758f25d43ba1fa9d3809d1ad`,
title id `0x4541038B`. That release boots to live gameplay on Windows (D3D12) and Linux (Vulkan) in the upstream
project; this port aims at the same boot path on Android.

## Installation

Android 10 (API 29) or newer, arm64, with a **Vulkan 1.1** driver or newer.

1. Install the APK.
2. Open **The Sims 2 Android** and allow **all files access** when it asks (on Android 10, the **storage** permission).
3. Copy the game into `/storage/emulated/0/Sims2`, or into a `Sims2` folder at the top of your SD card: the release
   this build was made from, either as a disc image (`.iso`) or as `default.xbe` with its `DATA` and `movies` folders
   beside it. The app creates the folder once access is allowed, and starts the game as soon as it finds the files.
   A copy in the app's own `Android/data/com.datfooldive.sims2/files/assets` works too.

The saves (`hdd`) live in the game's folder, beside its files, so uninstalling the app does not take the progress with
it. `settings.toml` stays in the app's own files folder. There is no log file on the device: the release writes its
Report and Error lines to logcat (`adb logcat -s sims2`).

## Controls

The game only ever reads an Xbox pad, so the on-screen controls (and a real controller, and a keyboard) are
translated into one on port 0.

| Touch / keyboard | Pad | In game |
| --- | --- | --- |
| left stick, `W` `A` `S` `D` | left stick | walk; menu navigation |
| D-pad, arrow keys | D-pad | menu and dialog navigation |
| right stick (floating, fixed or swipe) | right stick | rotate and zoom the camera |
| A | A | accept, interact |
| B | B | cancel, back |
| X / Y | X / Y | |
| LT / RT | triggers | |
| Start | Start | pause menu |

The controls' layout is editable in the settings panel (**MOVE CONTROLS**), and their opacity is a setting too.

## Build

The PC side needs a C++20 host compiler, CMake 3.22 or newer (the SDK's own `cmake` and `ninja` from the Android SDK
work), Git, and the Android SDK with NDK r29 and CMake 3.22.1. The APK side needs JDK 17 or newer.

```bash
# 1. put the game in assets/ (default.xbe, or the .iso beside it)
# 2. recompile: writes generated/game (15 to 60 minutes the first time)
cmake -S tools/host -B out/host -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build out/host
./out/host/xbe_recomp config/game.toml --xdk sdk/xdk

# 3. APK
./gradlew assembleRelease
# app/build/outputs/apk/release/app-release.apk
```

`build.sh` does all three steps on Linux, `build.bat` on Windows. On Windows the host compiler is MinGW-w64
(`g++` on `PATH`): the scaffold was built with WinLibs GCC 16, and the resulting `xbe_recomp.exe` needs the MinGW
runtime DLLs on `PATH` when it runs.

## Vulkan

The renderer (`native/vulkan.cpp`) needs Vulkan 1.1 and takes what the device offers above it, chosen at run time and
reported in the log: dynamic rendering on 1.3 (or `VK_KHR_dynamic_rendering`), timeline semaphores on 1.2, extended
dynamic state where available. HLSL from the title's XDK shaders is translated to SPIR-V by glslang at run time.

## Layout

| Path | What it is |
| --- | --- |
| `assets/default.xbe` | the game image the code was recompiled from (not in the repo) |
| `config/game.toml` | recompiler input: title, entry point, partitions, symbols |
| `generated/game/` | the recompiled C++ (not in the repo) |
| `sdk/` | the XboxXBE-Recomp SDK, branch `sims2-port-fixes` |
| `src/` | game-side host glue: settings, keyboard, touch pad hook, the frame-step fix and callback replacement |
| `native/` | the Android host: SDL window, Vulkan backend, touch, JNI bridges |
| `app/` | the Android app: launcher, activity, touch controls overlay, settings dialog |
| `tools/host/` | builds `xbe_recomp` for this PC |
