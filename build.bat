@echo off
rem The Sims 2 Android: recompiles default.xbe on this PC, then builds the APK.
rem Needs a C++20 host compiler on PATH (MinGW-w64 g++), CMake + Ninja, Git, the Android SDK and a JDK 17+.
setlocal
cd /d "%~dp0"

if not exist "assets\default.xbe" (
    if not exist "assets\*.iso" (
        echo   Put the game in the assets folder first:
        echo     %CD%\assets
        echo   It needs default.xbe, or the disc image ^(.iso^) beside it.
        exit /b 1
    )
)

if "%ANDROID_HOME%"=="" set ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk
if not exist local.properties echo sdk.dir=%ANDROID_HOME:\=\\%> local.properties

where cmake >nul 2>nul || (
    if exist "%ANDROID_HOME%\cmake\3.22.1\bin\cmake.exe" set PATH=%ANDROID_HOME%\cmake\3.22.1\bin;%PATH%
)
where ninja >nul 2>nul || (
    if exist "%ANDROID_HOME%\cmake\3.22.1\bin\ninja.exe" set PATH=%ANDROID_HOME%\cmake\3.22.1\bin;%PATH%
)

echo [1/2] Recompiled code
if exist "generated\game\x86_func_mapping.cpp" (
    echo       generated\game is there
) else (
    echo       building xbe_recomp and recompiling default.xbe: 15 to 60 minutes ...
    cmake -S tools/host -B out/host -G Ninja -DCMAKE_BUILD_TYPE=Release || exit /b 1
    cmake --build out/host || exit /b 1
    out\host\xbe_recomp.exe config\game.toml --xdk sdk\xdk || exit /b 1
)

echo [2/2] APK
call gradlew.bat assembleRelease || exit /b 1

echo.
echo   The Sims 2 built.
echo   app\build\outputs\apk\release\app-release.apk
echo.
