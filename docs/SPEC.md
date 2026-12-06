# Indoor Trainer for Mac — Project Spec

## Goal

Open the app, choose a preset, and pedal. The Mac sends each interval’s wattage to the trainer in ERG mode and saves what you actually rode. Build a native, offline app for one rider and one trainer. The first release consists of presets, a ride screen, and local history.

## Hardware

Target the first-generation Wahoo KICKR CORE (label WFBKTR4-1CC) over Bluetooth FTMS. The original CORE gained FTMS in firmware v1.1.1. The firmware version can be checked under Devices in the Wahoo app. Implement trainer control directly in the app. Confirm target-power support at connection time, subscribe to control-point indications, request control, and verify each procedure result. The trainer adjusts resistance to hold each target. Keep telemetry and command status distinct in the app.

## Rider experience

| View | Requirements |
| --- | --- |
| Workouts | Show trainer connection and control status, preset durations, and interval previews. Enter FTP once to use percentage-based presets, or select a fixed-watt preset. Remember the last trainer. |
| Ride | Show actual watts, applied target watts, time remaining in the current interval, next target, and a simple interval timeline. Show cadence only if the trainer supplies it. Provide Pause, Resume, End Ride, and a session-wide intensity adjustment in 5 percentage-point steps. |
| History | List date, preset, active duration, average measured power, and completion, early end, or interruption status. Ride detail shows the target and actual power chart, per-interval average watts, and CSV export. |

## Ride screen design

Ridgeline uses an original alpine overlook above the instruments. A trail dot moves toward a flag as the current interval elapses. The interval countdown remains prominent. Below it, measured watts, acknowledged ERG watts and the upcoming block lead into a full-session power profile. Both indicators freeze when the ride pauses. In self-paced testing the target slot shows lap-average watts.

## HYROX workout library

Mixed Doubles has eight 1 km runs separated by stations. Use the CORE to add aerobic work with less running impact and to manage training load alongside strength. Keep one weekly HYROX session with running and station transitions when tolerated. A systematic review found no clear short- to medium-term difference with partial cycling substitution, but the evidence does not establish that cycling reproduces running adaptations. These are original app prescriptions informed by cycling power zones and interval studies. Their effects on HYROX race times have not been directly tested.

| Preset | Exact blocks | Duration | Use |
| --- | --- | --- | --- |
| Easy Spin | 5 min at 50%, 15 min at 55%, 5 min at 45% | 25 min | Light spin after strength when legs feel good |
| Aerobic Base | 7 min at 55%, 28 min at 65%, 5 min at 50% | 40 min | Default standalone ride. Conversational effort |
| Aerobic Base Long | 8 min at 55%, 42 min at 65%, 5 min at 50% | 55 min | Saturday option when extra aerobic volume fits |
| Tempo 3 × 8 | 8 min at 55%, 3 × 8 min at 82% with 3 min at 55% between, 5 min at 50% | 43 min | First sustained interval ride |
| Threshold 3 × 8 | 10 min at 60%, 3 × 8 min at 95% with 3 min at 55% between, 5 min at 50% | 45 min | Progression from tempo once all reps feel repeatable |
| Over-Unders 3 × 9 | 8 min at 60%, 3 sets of 3 × (2 min at 90%, 1 min at 105%), 4 min at 55% between sets, 5 min at 50% | 48 min | Practice settling back into steady effort after a surge |
| Aerobic Power 4 × 4 | 10 min at 60%, 4 × 4 min at 108% with 3 min at 55% between, 5 min at 50% | 40 min | Optional hard ride when the week can absorb it |
| Easy Fixed Watts | 5 min at 60 W, 15 min at 80 W, 5 min at 60 W | 25 min | Ride before establishing FTP. Adjustable during the ride |

Targets are percentages of cycling FTP unless marked in watts. Resolve the plan at ride start, then apply session intensity, supported increments, and the rider ceiling. Validate every target. Display the effective target and any clipping. If an easy ride feels too hard to talk through or a quality ride becomes impossible to repeat, dial back intensity and record the effective targets. The Seiler cycling study informs the use of repeatable multi-minute bouts. Its protocol and population differ from these presets.

### Using the workouts alongside race training

Keep a weekly session for running and station transitions. The easy aerobic ride fits between demanding sessions. Use a quality bike ride or an FTP test in place of another hard workout when recovery allows.

## FTP testing

Offer a short ramp test, a self-paced 20-minute test, and manual FTP entry. Use the ramp as a convenient starting estimate and the 20-minute test for riders who prefer pacing or whose ramp estimate makes prescribed steady work consistently too difficult or easy. Keep subsequent comparisons on the same protocol and under similar conditions. A practical testing cadence is every 4–6 weeks when a new result would change training, ideally replacing a hard workout and scheduled on rested legs. Keep test history and ask before applying a new FTP. These are cycling training estimates. They do not prescribe HYROX running pace.

| Test | App protocol | Score |
| --- | --- | --- |
| Ramp | 8 min easy warm-up. Start at 80 W and increase by 20 W every 60 seconds in ERG. Let the rider select a gentler 60 W start and 15 W steps before starting. The rider selects End Effort at exhaustion. Provide a separate Abort option for voluntary early stops. Offer 5 min easy cooldown. | 75% of the best complete, contiguous 60 seconds of actual measured power during the ramp, including windows spanning steps. |
| 20-minute | 15 min easy building from easy to moderate, 5 min hard self-paced, 10 min easy, then 20 min at the hardest steady pace the rider can sustain. Cool down 5 min. Use verified low/manual resistance or free ride for scored effort and let the rider shift to pace. Show lap average, current watts and countdown. | 95% of mean actual measured power for the complete 20-minute scored effort. |

These are app-specific versions of common field protocols. TrainerRoad documents the 75% ramp convention. Competitive-cyclist studies support repeatability of a standardized 20-minute protocol and show that individual estimates can differ from 60-minute power. The factors are estimates. Show nearest whole watts and save the unrounded value, protocol version, start and step parameters, firmware, and qualifying measured data.

### Test implementation and data quality

- Add explicit warm-up, scored effort, cooldown, review, and invalid states. Use a dedicated test flow that shares telemetry and ride logging. Lock intensity changes during the ramp and show the end-effort control at all times. If the rider hits the configured ceiling mid-test, explain the limit and withhold the score.
- During the scored effort, a pause, disconnect, sleep event, or loss of the required trainer mode invalidates scoring. Preserve the partial ride. Never stitch together split efforts or use target watts. Keep genuine zero-power samples. Only score a ramp ended at rider-confirmed exhaustion. For ramp scoring only consider 60-second windows with one valid measured bucket per second. For the 20-minute effort require at least 95% measured coverage and reject gaps of more than three consecutive seconds. Average valid equal-duration buckets and show coverage in the result. These are app data rules, not published test thresholds.
- Qualify a ramp result only after at least three complete ramp steps and feasible targets within the verified trainer range. If cadence is available, show a falling-cadence prompt and allow the rider to end the effort. Never interpret missing cadence as zero or automatic failure. If the trainer cannot enter a verified self-paced mode, disable the 20-minute test with an explanation.
- On review, show current FTP, estimated FTP, protocol, best measured effort, and Accept or Keep Current. Apply a new value to future rides. For calculation checks, 260 W for the best 60 seconds yields 195 W, and a 220 W 20-minute average yields 209 W.

## Implementation

- **App.** Use SwiftUI, Core Bluetooth, and Swift Charts in a native Xcode project. Assume macOS 14 or later for the first release and document the supported macOS and Xcode versions at the first build. Add the Bluetooth usage description and Bluetooth entitlement if sandboxed. Build and run locally through Xcode.
- **Trainer adapter.** Keep discovery, capability checks, telemetry, and trainer commands behind one interface. Implement FTMS for the CORE, plus a simulated trainer for development. Serialize commands and reject stale responses across reconnects. Distinguish connected, controllable, and telemetry-only states. Allow pairing while stationary. Show “Pedal to start” until control is granted and a fresh power sample arrives.
- **Workout engine.** Use monotonic active time, independent of UI refresh and telemetry callbacks. Freeze it on pause or interruption. Send a target on start, interval change, intensity change, or resume. Pause if a control procedure fails or live power goes stale for five seconds. On an explicit Start or Resume, request an easy load and wait for acknowledgment. The lead-in lasts five seconds on Start and two seconds on Resume before active step time begins. Verify pause and end behavior on hardware using a supported stop or low-load command. On connection loss, report that resistance control is unavailable and never assume the trainer released the previous load. Resume requires fresh telemetry and reacquired control.
- **Ride storage.** Bundle preset JSON. Use local SQLite for sessions and timestamped samples, with one-second recording buckets and transactions every five seconds and at pause or end. Save a snapshot of the workout, FTP, and trainer identity. Record applied target, measured watts, optional cadence, and events. Leave missing samples blank, preserve real zeroes, and show data gaps on charts. Average only valid buckets during active riding. On relaunch, surface unfinished rides as interrupted. Export elapsed seconds, interval, target watts, actual watts, and optional cadence to CSV.
- **Scope.** Later releases can add custom workout editing, workout imports, external sensors, or FIT uploads. Routes, avatars, social features, and cloud accounts are outside this project.

## Reliability decisions and acceptance criteria

| Failure or ambiguity | Required behavior | Acceptance case |
| --- | --- | --- |
| Target written, trainer response missing | Track desired, sent, and acknowledged targets separately. A Bluetooth write completion alone leaves the target pending. One control procedure may be outstanding. Match its opcode, connection generation and result. After a three-second timeout invalidate the control session, discard queued work and require reconnection before another target. | Drop the indication, then deliver it late. The screen shows control lost and the late response cannot change the target or start the clock. |
| Pause, End or sleep during a command | Immediately freeze active time, clear queued targets and cancel transitions. When the pending procedure resolves, issue the supported unload or stop operation while connected. End remains usable offline. If unloading cannot be confirmed, display “Trainer load unknown — stop pedaling.” | Pause at a work boundary, rapidly change intensity, then end. No queued work target is sent after End. Completion of an older command cannot resume a ride. |
| Delayed interval changes | Use half-open step boundaries. Freeze step advancement if a new target is still pending, record the gap, and begin the new interval on acknowledgment. Record settling time as part of that interval. Use the same rule for ramp steps, but invalidate ramp scoring if a control delay interrupts the continuous effort. | Simulate a delayed acknowledgment at a boundary. Count each active second once. A jump in wall time cannot skip steps. |
| Reconnect or another app takes control | Enter interrupted state, invalidate the old connection generation and detach its callbacks. Reconnect can restore telemetry. Require explicit Resume, reacquired control and fresh power before restoring load. | Disconnect at a hard target, reconnect twice, then resume. The first requested load is easy and the saved interval position is preserved. |
| Missing or bursty telemetry | Use monotonic arrival times and half-open one-second bins. Average valid power readings within each bin and weight each populated bin equally. Never forward-fill. Parse FTMS optional fields by flags with length checks. Keep silence distinct from measured zero. | Two readings in one second and no reading the next produce one averaged value and one gap. An incomplete packet changes no metric. |
| Targets outside the device range | Intersect the supported device range with the rider ceiling and quantize to the nearest legal increment inside that intersection. If the intersection is empty or the range cannot be established on supported hardware, block ERG start and explain why. Record preview clipping. | A ceiling between valid increments always rounds to a legal value below the ceiling. Never send a negative, overflowing or unrepresentable target. |
| Storage or export fails | Use stable session IDs, unique session/bucket keys, versioned migrations and one transaction for samples, events and checkpoint. Finalization is idempotent. Pause on write failure and offer retry or end. Export via temporary file and atomic replacement. | Interrupt a commit and finalize twice. The ride appears once through its last committed bucket. An interrupted export preserves the prior destination. |
| FTP result changes on retry or cooldown | Freeze the scored time window at End Effort. Apply FTP and link its result ID in a single transaction only after rider acceptance. Store test protocol separately from workout version. | Cooldown adds no scored watts. Accepting twice creates one history entry. Decline, abort or invalid coverage leaves the current FTP untouched. |

### Scoring edge cases

For a 20-minute test, 1,140 of 1,200 valid buckets is the minimum. Four consecutive missing seconds invalidate the estimate even when coverage exceeds 95%. For the ramp, score the highest valid contiguous 60-second window across all scored steps, including the final partial step. Require full coverage of the last 60 seconds before End Effort to avoid silently understating a result after signal loss. Withhold a score after an unconfirmed exit from ERG into manual mode for either self-paced block. Both FTP tests must work before an FTP has been entered. Use rider-selected easy watts for the warm-up and cooldown in that case. Simulation results must be visibly labeled and cannot update real FTP history.

### Local data and release evidence

Keep trainer identifiers and ride data on the Mac. CSV export is deliberate and excludes Bluetooth identifiers. Show active and elapsed time separately, capture control events, and store the preset revision, effective watts and FTP used for each ride. A diagnostic export includes app version, macOS version, model, firmware and anonymized event times after preview. Exclude serial numbers, Bluetooth identifiers and personal paths.

Use synthetic trainer fixtures for automated development. Record the actual model family, firmware, macOS and app revision from the first integrated ride before marking hardware support verified. Track ERG, manual resistance, pause/unload and reconnect results separately. The public repository starts at the specification stage. Publish a runnable release only after the integrated ride and scoring checks pass.

## Build order and release checks

1. **Build trainer control into the app.** Implement the FTMS adapter and simulated trainer. Verify resistance changes and live power during the first full app ride.
2. **Run a complete workout.** Add presets, the ride screen, and pause/resume/end. Test step boundaries and a pause immediately before a transition with the simulated trainer. With control ready and no pending command, a running step should enqueue its target within one second, and a paused workout should resume from its saved position. Measure trainer response separately from app timing.
3. **Save and review a ride.** Complete a preset and end a second ride early. Relaunch and confirm both are in history. Force quit mid-ride and confirm the committed samples survive and the ride is marked interrupted. Verify the chart, averages, and CSV against known data with gaps and zero readings.
4. **Verify FTP tests.** Exercise ramp and self-paced mode changes, rolling averages across step boundaries, rejected incomplete tests, and applying a result to future rides.
5. **Run the release ride on a target Mac.** Ride a full preset with Wi-Fi off. Test Bluetooth loss, sleep/wake, another app holding the trainer, missing cadence, and an unsupported target. Confirm clear status, a usable End Ride control, and no automatic return to hard intervals after interruption.

## References

- [Wahoo hardware identification](https://support.wahoofitness.com/hc/en-us/p/hardware)
- [Bluetooth SIG Fitness Machine Service](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/)
- [Apple Core Bluetooth](https://developer.apple.com/documentation/corebluetooth)
- [Wahoo KICKR CORE firmware notes](https://support.wahoofitness.com/hc/en-us/articles/360000217839-KICKR-CORE-Firmware-Release-Notes)
- [HYROX Doubles race format and station rules](https://hyrox.com/wp-content/uploads/2025/06/25-26-Doubles-Rulebook_en-R1.pdf#page=16)
- [Running and cycling cross-training systematic review](https://www.frontiersin.org/journals/sports-and-active-living/articles/10.3389/fspor.2026.1843803/full)
- [Seiler et al. on cycling interval duration and intensity](https://pubmed.ncbi.nlm.nih.gov/21812820/)
- [Coggan cycling power zones](https://www.trainingpeaks.com/blog/power-training-levels/)
- [TrainerRoad ramp test scoring](https://support.trainerroad.com/hc/trainerroad-support/articles/360006903031-ramp-test-faqs)
- [Zwift FTP test descriptions](https://support.zwift.com/en_us/ftp-test-HypJnI_NH)
- [Borszcz et al. on 20-minute FTP reliability](https://pubmed.ncbi.nlm.nih.gov/31952081/)
- [Borszcz et al. on 20- and 60-minute FTP agreement](https://pubmed.ncbi.nlm.nih.gov/29801189/)
