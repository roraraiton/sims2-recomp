# Capturing a freeze from the diagnostic build

The installed debug APK is optimized and debuggable. Its matching unstripped
library is `out/freeze-diagnostic/libmain-loader-trace.so` (SHA-256
`3ec23e0cbdad2f4a36ee74bd467b4df44d507977f646de505f2bb0adc71c5fd0`).
The APK SHA-256 is `2a3834b17c25413f780d721bb92b5dbb9d3344019af3c7be7d77aee53316db8a`.
Earlier symbol files are kept separately for their respective captures.
Keep them: rebuilding can change the addresses.

For a future freeze, preserve the process and identify the device and PID with
`adb devices` and `adb shell pidof com.datfooldive.sims2`. Save
`adb shell run-as com.datfooldive.sims2 cat /proc/PID/maps` before attaching.
The NDK's arm64 `lldb-server` can be pushed to `/data/local/tmp`, copied using
`run-as` into the app's `files` directory, and made executable there. Start it
using `run-as com.datfooldive.sims2 files/lldb-server gdbserver
unix-abstract://sims2-debug --attach PID`, then forward an unused local TCP
port to `localabstract:sims2-debug`. Connect the matching host LLDB with
`gdb-remote PORT`, run `thread backtrace all`, and run `detach` immediately.
Save the complete output. The debugger pauses the game during capture and can
disrupt it or lose unsaved progress. Do not run this while the user is playing
without warning.

The device does not provide symbolized module names to this LLDB. For this APK,
the uncompressed `lib/arm64-v8a/libmain.so` begins at APK file offset `0x1F24000`.
In the saved maps, the `r-xp` mapping of `base.apk` at that offset begins at
the library load address. Subtract that address from a stack PC within the
mapping and pass the result to the NDK's `llvm-addr2line -Cfipe
out/freeze-diagnostic/libmain-loader-trace.so`. This offset is specific to this APK; recheck
the ZIP data offset if the APK changes. The first test successfully captured
thread stacks and detached; a second check failed on a module-list command
before detach and the game crashed. Avoid putting an optional module-list
command between attaching and detaching.
