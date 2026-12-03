# Save crash, diagnostic build

The device log is `out/latest_save_diagnostic.log` and contains private device
information. At 03:04:14.698 guest thread 9375 reported that object 824B7F50's
resource table changed from 81DB1780 to zero, with active=0, frame 57229.
The same object and table had been initialized on that thread at 02:59:08.734.
At 03:04:14.699 guest thread 9361 attempted a virtual call on object 824B7F50
from guest 001B052B. The object supplied 003EFFA4 as its vtable and the slot
at +38 yielded 003EFFD4, which is not a recompiled function. The runtime
aborted on the invalid indirect call. The earlier special case for a null
callback at this site cannot handle this nonzero target.

The list at engine object +2C2C0 contains borrowed object pointers: guest
001AFC18 appends each pointer, and 001B0520 reads and calls it later. The
resource release is observed on a different thread immediately before the
invalid call, strongly suggesting a lifetime race. The log does not establish
exactly when the object was destroyed or which synchronization invariant
failed. In particular, it does not prove that changing the indirect-call
fallback, skipping the object, or locking just the table-release function
would restore correct ownership. Investigate the list's construction,
teardown, and allocator lifetime as a single protocol before choosing a fix.

The captured vtable value 003EFFA4 is not an arbitrary image-data address: it
lies at offset 0x2E4 within the heap object at 003EFCC0, initialized by
`sub_001B55A0` and used for the game's allocator. With the allocator's bin
layout (+0x2C, eight bytes per sentinel), it is bin sentinel 87; the invalid
target 003EFFD4 is another sentinel in that same array. `sub_001F4180` writes
free-list links into the first words of a freed allocation. These addresses are
strong evidence that the list used an object after its allocation was freed,
rather than simply finding a missing callback. The older null-target crash at
the same call site likewise had a heap address in the vtable register, but
its captured state cannot alone prove the allocator history.

Static follow-up: `sub_001A6640` calls `sub_001AF040`, which removes the
object from the primary array at manager+2A2AC. The rendering pass
`sub_001AF7F0` separately constructs the array at manager+2C2C0 and later
iterates it without retaining each object. Some derived destructors, including
`sub_000342F0`, remove their object from the manager before their base resource
release. Other object types reach `sub_001A6640` through different destructors.
Therefore wrapping only `sub_001A9330` cannot protect every borrowed object,
and the original log does not prove which destructor ran for 824B7F50.
For example, `sub_00032A10` changes the object's vtable at 00032A2E before
calling `sub_001AF040` at 00032A6C. `sub_000342F0` likewise changes its vtable
at 0003430E before its removal call at 00034371. A mutex taken only inside
the removal function would therefore permit the frame to run concurrently
with the beginning of destruction, even if it prevented the final free.

The workspace now has a bounded diagnostic around the entire frame and the
manager's object-removal routine. When different guest threads overlap on the
same manager it records the remover's guest stack. This is instrumentation,
not a synchronization fix. It was installed only after the native game threads
had exited; the installed APK's SHA-256 was checked on the device. The log and
matching symbol file remain the evidence for the earlier captured crash.

The first world-overlap diagnostic APK SHA-256 was
`9752056a931285312e8b40f98857210cf590e94c212d4f40dd4221a9f1793a90`;
its unstripped library is `out/freeze-diagnostic/libmain-world-trace.so`, SHA-256
`4662f6314d80ca8a522531337e9fb56c8c5bafb43a255b4fd4f81b46e2c4cbcc`.
The prior crash uses `libmain.so`, not `libmain-world-trace.so`.

The subsequently installed loader-handoff diagnostic APK has SHA-256
`2a3834b17c25413f780d721bb92b5dbb9d3344019af3c7be7d77aee53316db8a`.
Its matching unstripped library is `out/freeze-diagnostic/libmain-loader-trace.so`,
SHA-256 `3ec23e0cbdad2f4a36ee74bd467b4df44d507977f646de505f2bb0adc71c5fd0`.
It also logs loader pause calls and jobs that enter while the pause flag is
set; such an observation alone does not prove why that ordering occurred.

## Guest scheduling lead

The desktop source's `docs/analysis-startup.md` identifies `sub_001E58E0` as
the guest task-thread setup path. In the current generated code it creates a
thread suspended, maps its requested priority through the image table at
002F3E40, and calls the Xbox thread-priority wrapper. The table begins with
priorities -2, -15, -1, 0, 1, 2 and 15. The runtime's
`KeSetBasePriorityThread` records the value in `Thread::priority`, but the
host-thread creation code does not use that value for scheduling. Thus guest
priority ordering is not reproduced. This is a concrete compatibility gap,
not proof that it caused this crash: the crash log does not identify either
thread's guest priority or show a missing priority-dependent handoff. A fix
must not assume that changing host thread priority alone supplies object
lifetime synchronization, especially on a multicore host.

One concrete priority call in this area is for the guest thread whose literal
name at 003147D0 is `HDD Copy Thread`: `sub_001EDE00` creates it with priority
index 0 (-2). This identifies a background copy task, not the thread that
freed the crashing object. It is not sufficient evidence to attribute the
save crash to priority emulation.

The guest also names the task started by `sub_001D5ED0` `Resource Loader`
(string at 00313D68). It creates that task through `sub_001E58E0` with
priority index 4, which maps to +1; the application task uses index 3 (0).
Its task vtable dispatches to `sub_001D75B0`, which dequeues work and invokes
`sub_001D7650`. The latter handles multiple request types and includes virtual
calls capable of dispatching arbitrary resource operations. These facts make a
loader/frame handoff worth tracing, but the crash log does not identify thread
9375 as the Resource Loader and direct-call analysis cannot resolve its virtual
targets. No conclusion about the crashing teardown's owner follows yet.

The loader has a scheduling-sensitive pause/idle handshake. In the loader
object, `sub_001D5A90` sets the pause flag at +0x92, and `sub_001D5B20` reports
whether it is busy using the queue, pause flag, and active flag at +0x91. In
the loader loop `sub_001D75B0`, +0x91 is cleared before waiting for queued
work; after a dequeue it checks +0x92 and, if not paused, sets +0x91 before
executing a job. These separate reads and writes permit a multicore
interleaving in which the loader reads pause=0, the caller sets pause=1 and
observes active=0, then the loader sets active=1 and starts the job. On a
single CPU, the +1 loader task cannot be preempted by the 0-priority
application task in that short interval while it remains runnable. This is a
specific compatibility hazard, but neither a call to the pause method during
the captured save nor the identity of the teardown thread has been observed.
The pause method itself does not wait for a running job; a safe correction must
preserve the game's actual pause/busy protocol and avoid blocking a job that
waits for the calling thread.

The loader constructor stores its instance at 00352B88. Its vtable's +0x80,
+0x84 and +0x48 slots respectively select pause, resume, and busy-query.
The application vtable +0x10 calls `sub_001C24E0`, which sets global 003B8165
and calls the loader pause slot. Application vtable +0x14 calls
`sub_001C2500`, which resumes the loader. `sub_001BD700` invokes these slots
when entering and leaving a screen state, respectively. This establishes a
real screen-transition handoff using this loader, rather than an unused helper.
It still does not establish that this specific save used the pause path or
that guest thread 9375 was the loader.

At 001BD801 the transition invokes the application pause slot and then
immediately enters the incoming screen's virtual initialization at 001BD825;
there is no loader-busy query between those instructions. Therefore fixing
only `sub_001D5B20`'s reported busy state would not protect that transition.
Conversely, making pause synchronously wait for the current loader job could
deadlock if a job waits for application-thread work. The loader's dispatcher
`sub_001D7650` makes several indirect calls through job-supplied objects, so
its possible waits cannot be exhausted from the direct-call graph alone.
One concrete loader dispatch branch calls `sub_001BAE30`, which acquires the
resource manager's virtual lock at manager+4, invokes `sub_001BAFA0` while
holding it, and releases the lock afterwards. Waiting for loader completion
from code that already holds a lock needed by this path is therefore a real
lock-order concern; the captured crash does not include enough of either
thread's lock state to determine whether that cycle occurs.
