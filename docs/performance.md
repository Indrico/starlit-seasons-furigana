# Performance investigation

## Local alpha.5 test build

The Windows build `v0.3.0-alpha.5-local.1` adds an optional upper limit on
MV/live frame rate. With the game closed, set `mv_fps_limit = 60` in
`StarlitFurigana/user-settings.ini`. The default is 0 (off). Integer values
from 30 to 240 are accepted. The master switch disables this feature. F7
only changes annotations.

The 250 ms lifecycle tick applies the ceiling on entry to a performance,
including the manager's pause and photo screens. A stricter positive limit
stays in place. On exit the mod restores the previous numeric `t.MaxFPS`
value if its ceiling is still active. Attempts during map travel are bounded
to 12 ticks per transition. The steady state makes no console calls. Check
the UE4SS log for an unsuccessful transition. The mod does not save graphics
settings or change driver settings. Because Unreal gives console writes
[higher priority than game settings](https://dev.epicgames.com/documentation/en-us/unreal-engine/console-variables-in-cplusplus?application_version=4.27),
restart the game if a change to the native FPS option does not take effect.

During a local alpha.4 performance capture at 1080p, 116 of 9,465 present
intervals exceeded 33.33 ms. The GPU reported software thermal slowdown
throughout the overlapping samples. Repeated memory clock drops coincided
with bursts of slow frames while the annotation guard was suspended.
Separately, switching applications reduced displayed frame rate while the
game continued to submit frames faster. These observations do not establish
a driver defect or rule out other sources of stutter.

An instrumented development build exercised a simulated performance on the
title screen. PresentMon recorded 720 frames in the 12-second window with
the 60 FPS ceiling, then 1,648 frames over ten seconds after restoring the
previous unlimited value. These samples verify the transition. They do not
measure cooling or frame pacing in a song. Repeat a sustained MV with the
same stage, camera, driver, and window focus before comparing results.

## Alpha.4 scheduling and startup comparison

The fast UI timer now pauses during a performance. On the pinned loader, a
private Steam startup test fed the guard a simulated manager transition.
The counter stayed at 157 for 3.02 seconds after pausing and advanced by 201
calls in the next five seconds after resumption. A renderer was present both
before and after. This exercised real UE4SS timer dispatch with a simulated
manager. The later local MV measurements are summarized above.

### Scheduling tests

An offline replay fed 346 recorded Album TextBlock identities in their captured
order into the two versions of the Lua scheduler. Three incomplete multiline
records used empty text. Both versions matched the same 30 labels. The test
used 20 ms timer steps, mocked visibility and geometry ready at step two,
and zero simulated costs for native calls, layout and painting.

| Scheduled application | First | Median | Last |
| --- | ---: | ---: | ---: |
| Alpha.3 | 40 ms | 420 ms | 860 ms |
| Alpha.4 | 20 ms | 40 ms | 100 ms |

These numbers isolate queue delays. They cannot predict time to visible pixels.
Separate regressions cover geometry, row map and visibility becoming ready one
tick after admission. Each case took 260 ms in the old scheduler and 20 ms in
the new one under the same simulated clock. Repeated assignments of identical
text no longer reset a completed overlay. Real screen animations, native font
work and large numbers of active controls can still delay a reading.

### Startup captures

On 2026-12-12 both Windows ZIPs were installed in turn on the same machine,
using the existing 1920 x 1080 settings. One 30-second PresentMon v1 sample
per version started about three seconds after the logo-skip log. Neither run
received menu input. A separate local helper requested normal game exit after
the sample. The helper is absent from both packages.

| Version | Frames | p50 (ms) | p95 (ms) | p99 (ms) | Maximum (ms) | >33.33 ms | >50 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Alpha.3 | 4,817 | 6.079 | 7.413 | 7.720 | 39.515 | 1 | 0 |
| Alpha.4 | 4,830 | 6.083 | 7.423 | 7.916 | 19.835 | 0 | 0 |

Median intervals were similar. Alpha.4 had a slightly slower p99 and a smaller
maximum. A single startup sample per package cannot establish a general
performance change or represent a live performance.

### Revisiting the earlier spikes

`tools/summarize_frametimes.py` now reports the median valid `msGPUActive`
for intervals on either side of 1000/30 ms. Missing GPU values do not exclude
frame intervals from the original statistics. These are same-row associations.

| Historical capture | Slow frames | GPU median on slow frames | GPU median on other frames |
| --- | ---: | ---: | ---: |
| Before MV suspension | 8 | 6.414 ms | 7.786 ms |
| Alpha.3 MV with suspension | 141 | 36.348 ms | 7.939 ms |
| Alpha.1 held dialogue, run 2 | 9 | 2.689 ms | 3.285 ms |

The GPU was active longer during many alpha.3 MV spikes. The other captures
show a different pattern. These traces do not identify the responsible workload.
Repeat the same song, stage and camera interval with the base game, loader and
full mod before attributing the stalls. No graphics settings were changed.

## Alpha.3 UI preparation and MV/live suspension

The performance gate uses a single initial `LiveManager` snapshot and queued
construction notifications. The native manager was absent in S4U setup, present
in the running performance, and absent after returning to setup on this build.
Cached validity/identity checks are throttled to 250 ms; a native line assignment
can check earlier. There is no repeated global scan to detect music or scenes.

While suspended, the UI timer returns before registry admission, lookups,
geometry, font prepasses, and generated run updates. SetText callbacks return
before reading their context. The 250 ms dialogue/menu discovery loop also
returns. Existing overlays and backlog sizing restore once on entry. The
loader/native bridge stay loaded; trivial timers and queued object references
remain. Synthetic integration checks verify no discovery scans, native line
updates, or UI ticks during suspension, then verify rendering resumes.

Outside performances, UI callbacks and the timer share a cooperative six-ms
budget per 16 ms window; a single callback can use up to four ms. Native
operations may exceed those deadlines. Shared UI metrics are bounded to 4,096
entries and keyed by font/style/size/DPI/geometry scale; each renderer also keeps
its existing local bound. Ready geometry can finish in a native assignment
callback. Native text remains visible during cold preparation. New-screen
admission, first valid geometry, and screen animation can still delay readings;
private geometry-ready timing probes do not establish zero first-frame pop-in.

Two exploratory 60-second captures used S4U, SESSION!, five idols, the live-house
stage, auto camera, and a 1920 x 1080 client on 2026-11-06:

| Capture | Frames | p95 (ms) | p99 (ms) | Maximum (ms) | >33.33 ms | >50 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Before suspension (candidate, private read-only inspection installed) | 7,472 | 11.086 | 13.484 | 128.710 | 8 | 4 |
| Alpha.3 clean ZIP, suspension active | 6,744 | 12.517 | 37.854 | 49.015 | 141 | 0 |

Both raw captures are retained privately. The inspection snapshot was triggered
immediately before the first capture; it may overlap its initial seconds. The
song/camera phases and capture start times were not synchronized. These are
not a controlled before/after comparison. The suspended build has a worse p99
and more intervals above 33.33 ms in its sample; the smaller maximum and zero
>50 ms intervals do not establish an overall improvement. Frame pacing remains
an open issue even with the furigana work gate active. CPU/GPU attribution and
matched-scene vanilla/loader comparisons are still needed before assigning
those stalls to the game, loader, native bridge, or other system activity.

The measurements below remain historical and must not be attributed to alpha.3.

## Historical alpha.1 name/menu/backlog package

The late v0.3.0-alpha.1 candidate before the final deferred backlog-end adjustment
was installed without a private probe or inspection mod. The same local
1920 x 1080 Haruka Kizuna No.001 first held line
was measured three times for 120 seconds, using the PresentMon method below.

| Run | Frames | p95 (ms) | p99 (ms) | Maximum (ms) | Frames >50 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 19,773 | 6.858 | 7.197 | 11.090 | 0 |
| 2 | 19,531 | 6.851 | 7.248 | 815.323 | 7 |
| 3 | 19,774 | 6.784 | 7.184 | 8.112 | 0 |

Runs 1 and 3 had no intervals above 33.33 ms. Run 2 had nine, including seven
above 50 ms, mostly clustered around 74-78 seconds. The cause was not attributed
by this capture. These outliers remain a performance follow-up; p99 alone must
not be used to describe the build as stutter-free. The v0.2 exact-ZIP reference
from 2026-11-04 had p99 6.848 ms and maximum 10.625 ms in that scene. There
is no new same-session paired baseline, so these measurements cannot establish
whether the outliers came from the mod, the game, or other system activity.

The final ZIP changes only when the backlog-end correction is requested after
row growth; the held-line matrix was not repeated for that change. Final-package
functional checks are recorded separately in [runtime verification](runtime.md).

A separate 120-second automatic-progression capture of the final ZIP in the same replay recorded
19,773 intervals, p95 6.740 ms, p99 7.151 ms and maximum 11.014 ms, with zero
intervals above 33.33/50 ms. Manual progression was restored afterward. An earlier
candidate's automatic capture contained one unattributed 115.130 ms interval;
clean samples do not remove the open performance limitation.

UI discovery is incremental, text/image admissions are separate, and live
notifications outrank an unfinished initial snapshot. Existing overlays have
rotating priority within half the budget during focus/scroll changes, leaving
time for newly visible sources; root visibility is shared and inactive
screens skip text lookup. Negative and positive reading lookups are bounded.
Native font prepasses and generated runs checkpoint their cached work on the
registered game-thread Lua state. The two-millisecond QPC budget is cooperative;
one native operation can exceed it. It must not be described as a hard limit.

The detailed v0.2 investigation and measurements follow for historical context.

## v0.2 dialogue optimization

The performance work targets repeated game-thread discovery and dialogue
preparation in v0.2. It preserves the accepted font sizes and compact window.

## Changes

- Each relevant class has one initial object snapshot and one
  [UE4SS construction notification](https://docs.ue4ss.com/dev/lua-api/global-functions/notifyonnewobject.html).
  Notifications queue objects until the game thread can inspect initialized
  fields. Expired or renamed objects are removed, including reused addresses.
  Native dialogue events resolve the registered owner by address and register
  its exact text widget directly. If an assignment precedes notification
  delivery, a bounded owner-class recovery scan handles that miss.
- Options, logo handling, native dialogue, and idle ticks no longer repeatedly
  call `FindAllOf`. The 250 ms tick handles registered widgets, menu input,
  geometry changes, and the bridge-unavailable typewriter fallback.
- A single `LoopInGameThreadWithDelay` timer replaces async callbacks that
  repeatedly scheduled work onto the game thread. Input callbacks queue commands
  for that timer, and native bridge initialization uses a direct game-thread
  delay. This avoids repeated cross-thread creation of Lua callback references.
  Testing exposed invalid-reference errors and a crash stack also present in
  the old comparison runtime. An [upstream report](https://github.com/UE4SS-RE/RE-UE4SS/issues/1180)
  describes the matching scheduling hazard. The timer API was checked against
  [the pinned loader's source](https://github.com/UE4SS-RE/RE-UE4SS/blob/236adf26/UE4SS/src/Mod/LuaMod.cpp).
- Native events read and look up each changed complete line; idle native ticks
  reuse that text. Geometry includes the expanded viewport-dependent size.
- Font measurement prepasses only its measurement TextBlock. It no longer
  prepasses every generated child for each new measured string.
- Each renderer keeps at most 2,048 cached widths, separated by base/ruby role
  and size. Font and style belong to that renderer; a DPI scale change clears
  measurements. Layout state is limited to the current line/pages. Plain runs
  allocate a base TextBlock; a ruby TextBlock is created only when needed.
- Generated-widget bookkeeping uses weak values, so it does not accumulate
  names of expired widgets. Routine discovery/matched-line logs are disabled;
  startup, controls, and failures remain visible in the log.

## Measurement method

Local measurements use game 1.61 / Steam build 8278842, an actual 1920 x 1080
window, Ryzen 7 6800H, and RTX 3070 Laptop GPU. Graphics settings stay unchanged.
The stable scene is the first held line of Haruka Kizuna No.001 in Album.
Three independent 120-second captures sample that unchanged-text interval.
Automatic progression is measured separately with the normal 3-second minimum
and 8 characters/second preferences. Loading and menu navigation are excluded
from the held-line captures.

[PresentMon 2.6.0](https://github.com/GameTechDev/PresentMon/releases/tag/v2.6.0)
records `--v1_metrics` with `--process_id`, `--timed 120`,
`--terminate_after_timed`, `--no_console_stats`, and `--no_track_input`.
The reported metric is `msBetweenPresents`, the interval between application
Present calls, rather than display latency. Percentiles use nearest ranks.
Use `python tools/summarize_frametimes.py capture1.csv capture2.csv` to reproduce
the aggregate calculations. Raw captures and private instrumentation remain
outside Git and player packages.

A separate private Lua probe times discovery, lookup, font measurement, layout,
widget construction, attachment, and native line callbacks using `os.clock`.
Its millisecond resolution makes tiny operations appear as zero; nested costs
must not be added together. It also observes Lua heap and live renderer/pool
counts. The probe does not record original dialogue. Comparative profiled
sessions use the same probe overhead; final package checks exclude it.

## Results

The first comparison used the functional v0.2 implementation at `f013ad5` and
the optimized candidate. All six held-line captures lasted 120 seconds:

| Build / run | Frames | p95 (ms) | p99 (ms) | Maximum (ms) | Frames >50 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Functional v0.2 / 1 | 15,238 | 8.079 | 59.715 | 391.290 | 470 |
| Functional v0.2 / 2 | 15,184 | 8.111 | 60.119 | 369.484 | 469 |
| Functional v0.2 / 3 | 15,167 | 8.104 | 59.744 | 361.850 | 471 |
| Optimized / 1 | 19,776 | 6.508 | 6.850 | 14.837 | 0 |
| Optimized / 2 | 19,775 | 6.489 | 6.849 | 10.886 | 0 |
| Optimized / 3 | 19,773 | 6.501 | 6.858 | 8.084 | 0 |

A separate 120-second automatic-progression capture in the same replay gave
p95/p99 of 8.053/60.585 ms before optimization and 6.492/6.864 ms afterward.
Frames above 50 ms fell from 481 to zero. This window includes the initial held
line and subsequent native transitions, rather than 30 transitions per capture;
it does not satisfy that broader planned sample-count requirement.

The old probe measured approximately 25–30 ms for each menu/logo `FindAllOf`
call, with both repeated four times per second. The roughly four >50 ms frames
per second match that cadence. The optimized probe observed exactly one scan
per registered class through the held interval. The first native line callback
fell from 201 ms to 37 ms; initial attachment and cold font work still have a
cost. It constructed 21 objects rather than 27 for that line. The generated
text pool remained at 16 widgets and the width cache at 18 entries while held.

Early profiling also exposed invalid callback references and two matching
crashes, including one in the old runtime before the new object notifications
existed. Those early sessions are diagnostic evidence, not a stability result.
The optimized runs use game-thread timers and load the private probe directly
at mod initialization. Final player-package checks must also run without the
probe. These measurements concern one local scene and cannot establish a
guaranteed frame rate, full-game compatibility, or completion of the wider
planned loader-only/scene-transition acceptance matrix.

The revised-timer profiled session lasted more than 38 minutes without another
callback-reference error or crash. It included a complete 31-line Album replay,
a second replay with manual/auto and skip activity, F7 restoration, and the
Options master switch through mouse and F8. This is a sampled session, not
certification of every skip or choice path. A 30-minute sampler collected 61
memory snapshots: observed Lua heap ranged from 61.7 to 115.6 MiB and ended at
94.0 MiB after collection and scene changes. Held-line pool/cache counts stayed
constant; they reached zero after replay teardown. Scene loading and the probe
also allocate memory, so this does not establish leak freedom.

The exact final player ZIP was then installed with no private probe or inspection
mod. A further 120-second capture of the same held line recorded 19,774 frames:
p95 6.503 ms, p99 6.848 ms, maximum 10.625 ms, and zero intervals above 33.33 ms
or 50 ms. The line remained held throughout. This confirms the recurring-stall
result also applies to the uninstrumented package.
