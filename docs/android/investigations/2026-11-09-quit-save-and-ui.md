# Quit and Save crash — 2026-11-09

Evidence saved in out/current_quit_save_logcat.txt. Device process 8919, guest thread 11038, device log timestamp 15:54:07.594 (device clock may differ from host).

## Confirmed crash location

SIGSEGV at host 0x100000004 / guest 0x00000004. libmain relative PC 0x6BC71C and LR 0x6BC6E4 resolve with the current unstripped release library to __imp__sub_00033A80, generated/game/x86_recomp.2.cpp:21764. ARM64 disassembly confirms this is the load for guest instruction 0x00033B8F:

    movsx ecx, byte ptr [ebx+0x33D]
    mov edx, [ebx+0x110]
    shl ecx, 4
    mov ecx, [ecx+edx+4]   ; fault

The computed address is exactly 4. The resource pointer and index were loaded into host registers and are not necessarily reflected in the crash handler's cached guest ECX/EDX. Do not infer pointer values from the cached registers. Owner EBX is 0x82449530. This proves an invalid table lookup, not how the table became invalid.

The function is registered as a callback at guest 0x339F0 and passed to sub_001B0B00 at 0x339FC. sub_0002F790 has relevant lifecycle code: stores a new pointer at owner+0x110 at 0x2F96E; calls sub_00071B60 and sub_001B62B0 before clearing it at 0x2F995. Pending callback lifetime vs resource initialization/release is a lead, not a proven cause. Do not add a null guard that silently skips work without determining its contract.

Earlier world-load logs instead fault at guest 0xFFFF010B in the allocator. This run is a different fault site. A shared underlying cause remains possible but unproven.

## UI in the same process

15:53:28.337: kind 9 load dialog reads heights 32/32, rows=0.
15:53:28.390: native layout computes heights 321/57, rows=8.
15:53:28.408: reflow sends swfAnim=a0, movie enabled=1.
No subsequent height callback for this dialog. User reports broken cold-start load panel.

15:54:04.239: kind 15 save dialog computes heights 321/57, rows=8.
15:54:04.244: same a0 reflow immediately triggers reads 353/89, including padding.

Thus the animation command is issued in both cases but the redraw callback only occurs in the successful case. Missing native layout calculation is ruled out for this run. Do not patch renderer coordinates.

No source edits or APK installation were made during this investigation. Full phone log is local diagnostic evidence and should not be published.

## Further lifecycle analysis

sub_000335E0 (guest 0x339F0) queues draw callback 0x33A80 through sub_001B0B00. The queued record contains the owner object pointer at record+0x24. sub_001B0D30 sorts and drains the queued records, calling sub_001B0C20, which invokes the callback indirectly at 0x1B0D10. This establishes deferred execution rather than an immediate call.

The owner resource pointer at +0x110 is initialized to zero by sub_0002E880, allocated conditionally and freed conditionally by sub_0002F790, and also freed during sub_0002FAE0 teardown. Rendering routine sub_000335E0 checks owner+0x118, not owner+0x110, before queueing the callback. The crash is consistent with rendering a queued object after its resource was freed or before it was allocated, but the captured log does not distinguish those paths. Need instrument allocation, release, queue and callback for matching owner and frame, or establish the scheduling invariant from the engine before choosing a fix.

## Correction to lifecycle analysis

The earlier claim that sub_0002F790 and sub_0002FAE0 manage the draw owner's +0x110 is unsupported: they act on a different object type. The draw owner is constructed by sub_001A8FC0, and its resource table is allocated in sub_001A9940 and released in sub_001A9330. The diagnostics now instrument these correct functions. Whether release, initialization, or corruption explains the original fault remains unknown.

sub_001A97D0 replaces the draw object's model by calling sub_001A9330, loading a new model into +0x118, then rebuilding the table through sub_001A9940. sub_001AA420 also frees and rebuilds the table on the same live object. The deferred callback holds the owner pointer, rather than a snapshot of the table. This makes a table replacement between queuing and execution a concrete lifecycle possibility, but the logged crash cannot establish its ordering. The diagnostic now records out-of-range indices as well as null tables.

## Dialog asset archive boundary

The embedded s2c_comp_dialogbox BIGF header stores its total size little-endian, 0x28B0 bytes, at flashes.arc offset 0x1DCA9C. Within that extent the APT contains a0 and initBox and its constant pool contains getVariable, drawBox and drawBox2. gotoAndPlay and doReflow are absent from this component archive; those names must be resolved in the containing movie or the interpreter. Searching past the correct BIGF extent mistakenly attributes other components' strings to the dialog.

## Root movie asset

At flashes.arc offset 0x2A231B, s2c_root BIGF has length 0x19F7C and contains s2c_root.apt (offset 0x70, length 0x116F9) and s2c_root.const (offset 0x1176C, length 0x5FED). Within the root archive, doReflow appears at offsets 0x1493C and 0x16F48; swfanim at 0x168B4; gotoAndPlay at 0x14810, 0x16A14 and 0x17678. These are strings in the APT constant data, not proof of execution order. The relevant next step is interpreting the action records referencing those strings or tracing interpreter dispatch at runtime.

## Root constant references

The root .const file uses 8-byte entries beginning at relative offset 0x20, with type followed by a string offset relative to the .const file. The corresponding string-entry indices for swfanim, gotoAndPlay, and the later doReflow are 0x456, 0x479, and 0x4AB. The 32-bit occurrences found in root .apt lie within a sequential index table, so those occurrences alone do not identify the executing action. This rules out treating them as direct instruction references without decoding the action format.

## Existing APT parser

LibreSAGE/AptTools documents a Rust parser and AVM1 action model for EA APT assets: https://github.com/LibreSAGE/AptTools . Its documented legacy Apt Data:6 header support is relevant, but this game's Apt Data:7 must be tested. Rust cargo is not available in the current environment. The parser documentation identifies file-relative pointers and supports a path to decode action streams; do not assume compatibility without testing on this asset.

## APT decoder compatibility

The retrieved AptTools parser recognizes the game's short Apt Data:7 header as the classic short-header variant with four-byte pointers. It defaults the reported SWF version to 6 for any short tag; version 7 behavior therefore still needs validation. The decoder identifies opcodes A2/A3 as references into an active local constant dictionary, rather than direct references to the global const table. Searching for global constant indices in those opcode operands would be invalid. The aptinfo CLI can print decoded action streams once a Rust toolchain and its dependencies are available.

## Decoded reflow path

The decoded root widget script compares the lower-case XML field name to swfanim and invokes contextTopObj.gotoAndPlay(val). The dialog asset labels its second root timeline frame a0; that frame invokes initBox. initBox reads its width and height variables via getVariable and calls drawBox/drawBox2. The third frame executes Stop. Thus a0 is a legitimate replay of initBox, and the missing callback indicates failure to execute that frame action after gotoAndPlay, despite the native command being delivered. This is supported by parser output but must be confirmed against the game's version 7 interpreter behavior. The hypothesis that drawing code is using incorrect heights independently is contradicted by this path.

## Related APT implementation lead

A separate later EA APT implementation in out/b5-reference/src/SDKs/EATech/include/Apt/AptCIH.cpp implements jumpToFrame as a no-op when target equals current frame, and queues frame actions only when the frame changes. Its _gotoAndX calls jumpToFrame and sets play state. This is a version/platform comparison, not proof Sims 2 uses the same code. It provides a concrete explanation for why repeated gotoAndPlay(a0) might fail while already on a0. Verify matching guest function and runtime frame state before any correction.

## Readback and allocator evidence

The earlier world-load crash log contains a stale target readback rejection immediately before the allocator crash. The rejection establishes that a target's backing data changed, not that this particular readback caused corruption. Current code checks a guest heap free list before and after GPU readback, then copies pixels; these checks are not synchronized with the guest allocator's lock, so they cannot prove allocation ownership is stable during the copy. This is an unresolved race hypothesis; it should be analyzed alongside allocation lifetime and locking before modifying the renderer.

## Heap lock feasibility

The guest allocator uses the critical-section pointer at heap object +0x4F0 (0x3F2600 for the primary heap), acquired via RtlEnterCriticalSection in sub_001F42A0 and released after allocation. Vulkan Sync is executed by a detached host render thread; the calling guest thread submits and waits. The critical-section implementation identifies ownership through kernel::Current()->ethread, so invoking that guest lock on the host render thread without a valid guest Thread is unsafe. Acquiring it on the waiting guest thread could also deadlock if the renderer needs a lock held by that guest. A correct fix requires a proven ownership/lifetime protocol, not simply adding that critical-section call around the copy.

## Readback thread correction

Sync submits Op::Sync and waits, so VulkanBackend::Sync performs its pixel copy on the host render thread. In contrast, the wrapper's SyncLate directly calls inner_->DeliverLate on the calling guest thread; DeliverLate holds late_lock_ while validating and copying. If no completed late copy exists, SyncLate falls back to the host-thread Sync. Any lifetime synchronization must cover both paths and account for lock ordering. Merely moving all copies to the caller is an architectural change requiring a staging ownership design and deadlock analysis.

## Readback ownership limits

MemSig hashes the full buffer only up to 65536 bytes; larger targets use 64 samples of 64 bytes. Even a full content hash cannot distinguish allocation reuse when contents match (ABA). DirtyEpoch tracks resource dirty calls, not the guest dlmalloc allocation generation. OverlapsGuestHeapFreeRange checks bins for currently free ranges but does not prove a range remains owned by the same target when it has been reallocated. These checks reduce corruption opportunities but do not establish lifetime safety. A correct redesign needs guest suballocation generations or explicit surface lifetime tracking, plus synchronization for both Sync and DeliverLate.

## Allocator instrumentation scope

The three heap entry points sub_001F3B20, sub_001F42A0 and sub_001F4110 wrap a guest critical section, but generated code also directly calls sub_001F3BA0 and sub_001F4180 from other routines. A generation tracker installed only at the wrappers would miss direct allocation/free paths. To implement it correctly, first audit all direct callers and their locking context; intercepting the underlying allocator alone must also preserve synchronization and avoid recursion or changes to guest semantics.
## Direct allocator call audit

Every generated direct caller of sub_001F3BA0 or sub_001F4180 outside sub_001F4330 and sub_001F45D0 contains matching guest critical-section enter/leave sites (some generated duplicate functions represent overlapping code). sub_001F4330 is called by the locked sub_001F42A0 wrapper; sub_001F45D0 still requires caller audit. This suggests allocator-core hooks could observe additional paths while their callers hold the guest lock, but coverage of all heaps, allocation size, aligned allocations, nested calls, and lock order remain to be demonstrated.

sub_001F45D0 is called by sub_001F4550, which acquires the heap critical section before invoking it and releases afterward. sub_001F4330 is similarly called by locked sub_001F42A0. Thus every statically identified direct caller of the allocator core either contains critical-section calls or is beneath one of these wrappers. Indirect calls, cases with a null lock pointer, and whether all target allocations belong to this heap remain open.

## Indirect allocator references

A raw search of the XBE for little-endian absolute addresses 0x1F3BA0, 0x1F4180, 0x1F4330 and 0x1F45D0 finds no occurrences. This reduces the likelihood of absolute function-pointer dispatch to those exact entries but does not exclude computed pointers or alternate entry points. The primary heap object at 0x3F2110 is initialized by sub_001B5A00. Render-target addresses alone do not prove which heap or allocation owns them.

## Readback overlaps allocator fault

In out/latest_load_crash_logcat.txt, process 17558 logs a readback on render thread 19959 at 15:16:31.438 for 0x81601000 + 0x10000 (ends 0x81611000). At 15:16:31.440 allocator thread 19963 crashes with ECX=0x81609000, a heap node address inside that readback range. This is a concrete spatial and temporal correlation, not proof that the write caused corruption: the sync log precedes the actual copy, and the exact allocation ownership and ordering are unobserved. The earlier rejected target at 0x811A9000 is separate. Device-created back/depth surfaces use contiguous allocations, whereas this target's origin remains unverified.

## Symbolication caution

The current unstripped libmain.so was rebuilt after the 15:16 crash; resolving its old relative host PCs against this newer library produces an unreliable result. The recorded guest return 0x1F4155 identifies a call from locked free wrapper sub_001F4110 to sub_001F4180, consistent with a crash during free. The 0x81609000 register is inside the 0x81601000..0x81611000 target range, but the exact guest instruction and whether the overlapping sync completed before the fault remain unproven without the matching old binary or additional trace.

## Archived binary check

The workspace contains only the currently rebuilt libmain.so and APK. The presently installed APK path matches the later process 8919 build rather than the earlier process 17558 build, so symbolizing the 15:16 host PC from the installed package would also be unreliable. The later 15:54 crash was symbolized against its matching binary before rebuilding; its guest instruction is independently established as 0x33B8F. The earlier readback/heap overlap remains evidence of risk but not an established root cause.

## Correlation limits

The 0x81601000 target appears only once in the captured world-load log, at its sync trace. No matching creation, lock, or free event is logged, so the trace cannot establish its backing allocation or owner. The prior log line occurs before ReadBack() and before its post-readback revalidation. It is therefore not evidence that pixels were copied. Additional ownership instrumentation or the exact old binary would be needed to distinguish stale write from pre-existing heap corruption.

## Surface release and target cache

The renderer keys targets by guest data address and depth; EnsureTarget reuses an existing entry when dimensions, pitch and format match. ReleaseTarget is called on target replacement, and no guest-resource release notification was found in the Vulkan target cache path. The guest D3D internal release sub_00270FF0 can invoke sub_00270CF0 on a zero reference count. This establishes a possible address-reuse ambiguity in the cache, but external resource ownership and parent surfaces must be traced before adding invalidation: the internal release is also used for device-held references, and only final release of the backing storage is relevant.

## D3D final destruction

Guest function 0x270CF0 is a final resource destructor called from several paths, including the final internal reference release. Depending on resource type and flag bits, it calls 0x21C1A0 on backing data and separately on the header. 0x21C1A0 chooses between 0x21D17E and 0x21D0E0 based on allocation flags. Final destruction is therefore a better lifecycle observation point than every internal Release, but parent/alias ownership and renderer command ordering still need verification before introducing target invalidation.

## Destruction ordering

The guest final destructor sub_00270CF0 first calls sub_00275CD0 for most resource types; that console routine inspects device resource state and may submit/wait on hardware operations. The host render wrapper exposes WaitResource, which waits only for a previously recorded submitted use, and Flush, which submits the current batch and waits. No host target-cache invalidation is emitted by the guest final destructor. Merely adding WaitResource to destruction would not remove stale target or late-readback cache entries, and parent/alias ownership and current-batch references still need explicit treatment.

## Resource use and aliases

The host render wrapper records last_use_ by guest resource header; draw/copy operations mark their specific surface headers, while written_ and Vulkan targets are keyed by data address. D3D surface headers may refer to a parent texture, and the host IsBusy path explicitly checks its internal references. Consequently WaitResource(parent) does not by itself guarantee that a separate surface header alias using the same data has completed. A destruction fix must aggregate references by backing allocation or invalidate by data after all aliases are ordered, rather than assuming header identity equals storage identity. Wait submits the current batch when the recorded use belongs to it.

## UI lookup correction

The table at 0x31F778 contains gotoAndPlay at entry 0xA8 (0x31FCB8), but sub_0025579F bounds its hash result to 0..0x24, so it cannot resolve that entry through this code path. The earlier statement that this routine locates gotoAndPlay was too broad. It is a property lookup for the first 37 entries in the shared table; method lookup must be elsewhere. This corrects the investigation without attributing the missed frame action to an unverified handler.

## Table xref correction

A complete raw xref scan over the latter portion of the shared name table produced apparent references at 0x2564A4 and 0x226013; the latter is inside a relative-call instruction, and the former occurs amid executable instruction bytes, so neither is an absolute table-base operand. No verified direct reference to the method-table slice has been found. Future tracing should use instruction boundaries, vtables, or dynamic dispatch rather than raw four-byte matches.

## Method lookup class distinction

The other game's AptCIHMembers dispatch has a case 103 that lazily returns a native gotoAndPlay function. Sims 2 sub_00240331 also branches on 103, but its target 0x23EAA7 constructs an integer from global bits, not a timeline seek. Numeric member identifiers are therefore meaningful only with the receiving class and its lookup function. Matching identifier alone was insufficient. Search should focus on Sims 2's movie-clip object virtual member getter rather than unrelated class dispatch.

## Movie method candidate

sub_00249D3D has an identifier dispatch where 100 and 103 take special branches; 103 reaches 0x249E9E, creates/reuses an APT value, and queries a virtual function at [object vtable+0x68]. This is a stronger candidate for a movie member getter than the unrelated 0x240331 branch, but is not yet identified as gotoAndPlay. Trace the returned value and virtual target before asserting behavior.

## Candidate rejected

sub_00249D3D calls 0x257F9C, whose lookup table begins at 0x31FF90. Reading that table shows member ID 103 maps to docTypeDecl, not gotoAndPlay; IDs 100/104/105 are other XML-related members. It is an XML getter, so the earlier movie-getter candidate is rejected. IDs are reused across class-specific tables.

## Verified movie method lookup

Correction: the raw 0x2564A4 match is the displacement operand of a valid LEA at instruction 0x2564A1, not an accidental match. sub_00256475 uses table base 0x31F8A0 and supports indices 0..0xD3, including gotoAndPlay entry 0x31FCB8. Its caller sub_0024754A dispatches identifier 103 through jump table 0x248B54 to 0x2481A6, constructing a cached native function using pointer 0x24518B. Thus 0x24518B is the strong candidate for the real gotoAndPlay implementation; inspect its behavior and verify its neighboring ID 104 before applying changes.

## Sims 2 gotoAndPlay implementation confirmed

Movie member lookup resolves ID 103 to sub_0024518B, which invokes sub_002450DC with play=1. sub_002450DC resolves a string label using sub_00256E5B, converts to zero-based frame, then calls sub_00254CFC and sets the playing bit. sub_00254CFC compares target frame with current frame at sprite instance +0x18; at 0x254D28-0x254D2A it returns immediately if they are equal, before queueing frame actions at 0x254DCD. This confirms same-frame jumps do not replay a0 in Sims 2. However, no captured runtime frame state proves that the broken reflow encountered this condition; instrumentation is needed before changing behavior. Global alteration to goto semantics could affect other game animations.

## Late-copy cache lifecycle

ReleaseTarget releases cached images and erases the target but does not erase late_[data]. RecordLate resets the late ring only if width, height, pitch, or format differ; an address reused with identical metadata can retain old slots. DeliverLate checks frame recency and content signature but has no allocation generation. This is a concrete stale-cache risk, not evidence that the recorded crash took that path. A safe fix must invalidate the late ring in command order on actual backing destruction or generation change, while holding late_lock_ and respecting GPU buffer lifetimes.

## Diagnostic scope and retirement review

sub_00254CFC's entry takes the node in ECX and target frame at [ESP+4]; its sprite pointer and current-frame offset match the trace hook. The trace flag is active only within the synchronous a0 reflow call, so asynchronous seeks after the call returns would not be logged. Absence of a seek trace must therefore not be interpreted as a same-frame result. ReleaseTarget retires late buffers via ResetLate and the current frame's garbage list; SetAttachments does not acquire late_lock_. RecordLate and DeliverLate use that mutex, so no nested acquisition was found in this path. Runtime verification remains necessary.

The installed frame-seek diagnostic has not produced a log and pidof reports no game process. The requested user action remains pending. Static inspection confirms Vulkan target replacement now retires its late-copy buffers via the current frame garbage list; final guest destruction still has no ordered invalidation event. An API for ordered backing-store retirement would need to handle parent/child aliases, both color/depth keys, written_ state, and late copies before storage can be reused.

## D3D destructor storage cases

sub_00270CF0 derives type from Common & 0x70000. For type 0x50000 (surface), it frees Data only when Common has its high bit set; for 0x20000 it frees Data only when the high bit is clear; types 0x10000 and 0x60000 skip backing free; other types free Data. It always frees the header. Thus invalidating backing on every surface destructor would be wrong for child surfaces; any ordered retirement hook must follow the exact backing-free branch and account for aliases and resources not created by this destructor.

## Ordered invalidation integration constraints

The active gpu::Backend pointer lives in d3d8.cpp and is wrapped in ThreadedBackend. An ordered destruction notification would need to enter through that layer, submit preceding commands, remove the data address from written_, retire both color and depth target entries and late-copy rings on the render thread, then wait before guest backing is freed. DeliverLate runs concurrently on the calling thread under late_lock_, so the notification must serialize with it. A destructor hook at 0x270CF0 runs before the guest's own busy handling and may be invoked from multiple guest threads; this also requires confirming the thread safety and lock ordering of the D3D wrapper. The current interface has no such operation.

## D3D serialization constraint

The active backend and its recursive mutex are private to d3d8.cpp; Lock() exposes that mutex but the backend itself is not exposed. D3D HLE operations generally take the mutex before using ThreadedBackend's mutable current batch, use map and written set. A guest destructor hook outside this module would have to enter through an explicit d3d API that takes the same lock, rather than calling the threaded backend directly. That alone does not serialize guest heap frees that bypass D3D destruction or establish resource backing ownership.

## Script-invocation route

sub_00221750 accepts a scope/path argument at stack+0x10, a function name at stack+0x08, a result pointer, and an argument count, resolves the scope and invokes an ActionScript function. It may be a route to dialog initBox, but the exact nested movie path and timing are not yet established; invoking it blindly would risk calling the wrong object or running before the clip loads. The installed seek trace should first test whether the same-frame condition is actually responsible.

## Script scope constraint

Decoded iterateXML uses its context stack; contextTopObj is obtained via GetVariable on the stack's top string and then the swfanim branch calls contextTopObj.gotoAndPlay(val). This confirms the XML id is resolved indirectly through widget context, not necessarily a stable absolute path. Invoking initBox through the generic native API requires the resolved context string or movie node, and should not guess it from the label alone.

## Submission trace bounds

The submission hook obtains owner from ECX, matching 0x335E8, and checks the same table/index offsets used by both immediate and deferred draws. The count at +0x114 is set by 0x1A9974 before allocating the table. A count/index warning is diagnostic only: the exact semantic meaning of a negative or out-of-count index must still be established before changing behavior. The hook logs invalid submission but does not record every queued valid draw; absence of that log is weak evidence unless capture and log retention are complete.

## Post-fix observations

Process 29577 returned from a world and opened the load menu. At 02:14:08.184 the trace showed same-frame seek current=1 target=1 followed by height reads 353 and 89. out/after_return_ui_fix.png visually shows the full load panel, matching the desired reference. In-game save panel also appeared complete in out/current_fix_screen.png. This verifies the observed sequence, not all possible UI states.

The same run logged many draw material table transitions to null while objects were deactivated during world exit, but no reported invalid deferred draw or signal 11. This normal teardown alone neither proves nor disproves the earlier intermittent fault. The installed binary includes the deferred-draw trace but not the later submission hook.

## Painting investigation: readback layout

EnsureTarget stores described format and pitch, but not TextureDesc::linear. Both Sync and DeliverLate write each output row to guest + y*pitch using WriteGuestColorRow; SupportsGuestColorReadback includes swizzled formats 0x02..0x07, 0x38 and 0x39. DecodeLevel instead uses Morton addressing when TextureDesc::linear is false. Therefore a non-linear render target read back by these paths can be encoded in the wrong layout. This is a real general mismatch, but the glitched painting's format and whether it uses readback are not yet captured. A correction must carry actual d.linear (size can override format), distinguish storage footprint, update target and late-cache identity, and handle the read comparison path and both readback paths.
