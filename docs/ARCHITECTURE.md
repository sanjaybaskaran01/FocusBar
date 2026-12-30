# Architecture

FocusBar is a Swift package with two modules and no third-party dependencies.

```
Package.swift
├── TimerCore         library: pure logic, no AppKit or SwiftUI, unit-tested
├── FocusBar          executable: AppKit menu bar app with SwiftUI views
└── TimerCoreTests    XCTest suite for TimerCore
```

## TimerCore: logic you can test

Everything that decides *what is true* lives in `TimerCore`. It imports only Foundation and takes the current time, calendar, and clock readings as parameters, so tests can drive it through midnight, sleep, and clock changes without waiting or mocking system APIs.

| File | What it owns |
|---|---|
| `Session.swift` | The timer state machine: work, rest, pause, stopwatch, finishing early, single completion, and clock reconciliation. |
| `Activity.swift` | Activity segments, sources (apps and web pages reduced to domain + title), per-task On/Off labels, focus scoring, and the `SessionInsight` digest that the session story is built from. Also parses Chrome's AppleScript output. |
| `Progress.swift` | XP, levels, streaks and streak freezes, the daily goal, personal bests, and achievements. |
| `MenuBarDisplay.swift` | The menu bar title, symbol, tint, and spoken (VoiceOver) label for a given state. |

All persisted types are `Codable`, and optional fields are added in a way that still decodes files written by older versions.

## FocusBar: the app shell

The app target is thin. It owns scheduling, persistence, system integration, and views, and calls into `TimerCore` for decisions.

| Area | Files |
|---|---|
| Models | `TimerModel` (ticks, scheduling, rewards, persistence of the session), `ActivityModel` (foreground sampling and live drift), `GameModel` (progress persistence), `ChromeBridge` (Chrome tabs over Apple Events) |
| Menu bar and system | `FocusBarApp`, `MenuBarController`, `GlobalHotKeys` (Carbon `RegisterEventHotKey`), `CompletionAlerts`, `LoginItemModel` (`SMAppService`), `DockPresence`, `SystemClock` |
| Views | `FocusPanel` (popover and onboarding), `RecapView`, `InsightsView`, `SessionDetail`, `TimerPanel` (Settings), `StatChips`, `Ember` (mascot), `DesignSystem` (color, type, and shape tokens) |

The app runs as an accessory (`LSUIElement`), so it has no Dock icon. `DockPresence` switches it to a regular app while Insights or Settings is open so those windows show up in the Dock and ⌘-Tab, then switches back when they close.

## Timing: the deadline is the source of truth

A running phase stores a wall-clock **deadline**, not a remaining-seconds counter. Each tick computes `deadline − now`, so a missed tick, a busy main thread, or a sleeping Mac never makes the timer drift.

Wall-clock time can still jump (manual changes, NTP corrections). To handle that, the session also stores a **clock anchor**: a wall time paired with `mach_continuous_time()` (which keeps counting through sleep) and the kernel's boot session UUID.

On each reconcile:

1. If the boot ID matches, the expected wall time is `anchor.wall + (continuous − anchor.continuous)`.
2. If the actual wall time differs from that by half a second or more, the deadline shifts by the same amount and the anchor resets.
3. After a reboot the continuous clock restarts, so FocusBar falls back to the persisted wall deadline. Time that passed while the Mac was off can't be measured independently, and FocusBar doesn't contact a network clock to guess.

Completion fires once per phase run. Each run has an ID, a completion is recorded with a "pending acknowledgement" flag in the same saved snapshot, and rewards are keyed by that ID, so waking from sleep, relaunching, or ticking twice can't award a session twice. Phases never auto-advance: after work ends you start the rest (or skip it) yourself.

## Drift tracking is passive

FocusBar never interrupts a running session. Drift shows up only where you look: the menu bar flame changes from filled to outline, the mascot looks worried, and the panel says "Drifting on youtube.com".

How it's measured:

- **Apps.** While a tracked work session runs, `ActivityModel` samples the frontmost app (`NSWorkspace`) and idle time (`CGEventSource`). Two minutes without input becomes "No Recent Input", which still counts as focus because it's often reading. System sleep, display sleep, and user switching become "away". Unexplained gaps in sampling are recorded as "not observed" instead of being credited to whatever app was in front.
- **Chrome.** When Chrome is frontmost, `ChromeBridge` runs a small AppleScript through `/usr/bin/osascript`, off the main thread with a timeout, about every 3 seconds. It returns the active tab's URL and title. `TimerCore` immediately reduces the URL to its host (`docs.google.com`); paths and query strings are never stored. Incognito windows are recorded only as "Private Window".
- **Consent.** Chrome access uses macOS Automation (TCC). FocusBar checks consent silently and only asks when you click **Connect Chrome**. It never launches Chrome or triggers the prompt on its own.
- **Labels.** After a session, the recap lets you mark each app or site On or Off for that task. Labels are stored per task name. A site you haven't labeled for the current task falls back to the last label you gave it on any task, so the live drift signal improves with use. Anything unlabeled gets the benefit of the doubt and counts as on task.

**Focus %** is the share of observed foreground time that isn't marked Off Task. Screen-off time is excluded.

## Storage

| Data | Location |
|---|---|
| Timer state, task name, and settings | `UserDefaults` (`com.local.focusbar`) |
| Activity history | `~/Library/Application Support/FocusBar/activity.json` (owner-only permissions, 30 days / 100 sessions) |
| Progress | `~/Library/Application Support/FocusBar/progress.json` (owner-only permissions) |

Nothing is sent over the network.

## Why no dependencies

Everything FocusBar needs is in the macOS SDK: AppKit and SwiftUI for UI, Swift Charts for Insights, Carbon for global hot keys, `SMAppService` for launch at login, `UserNotifications` for completion alerts, and Apple Events for Chrome. Staying dependency-free keeps the build to one `swift build`, the binary small, and the privacy story easy to audit: there is no analytics SDK or networking library to read through.

## Design rules

Rules the UI follows:

1. **Color is never the only signal.** Drift changes the flame's shape and spoken label as well as its color. On/Off pills carry ✓/✕ and words. Charts have legends and labels.
2. **One primary action per surface.** Everything else is visually quiet.
3. **Celebrate completions, never nag.** Rewards animate at transitions only.
4. **Every color is a light/dark token** in `DesignSystem.swift`. Views don't hard-code colors, apart from the mascot artwork and white-on-color text.
5. **Respect Reduce Motion.** The mascot freezes and confetti is skipped.
