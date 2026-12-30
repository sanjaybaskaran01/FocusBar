<p align="center">
  <img src="assets/app-icon.png" width="128" height="128" alt="FocusBar app icon">
</p>

<h1 align="center">FocusBar</h1>

<p align="center">
  A macOS menu bar focus timer that notices when you drift off task and shows you where your time went, all on your Mac.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/dependencies-0-brightgreen" alt="Zero dependencies">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License">
</p>

<p align="center">
  <img src="assets/screenshots/insights-sessions-light.png" width="820" alt="Insights showing one session as a story: a 93% focus score, a summary sentence, four stats, and a timeline of when you drifted">
</p>

## Features

### Menu bar timer and stopwatch

- Countdown work sessions (15, 25, or 50 minutes from the panel, or any length up to 12 hours in Settings) or a stopwatch that counts up until you press **Done**.
- The menu bar shows the time left and a flame icon. Click it for the panel, or right-click for a plain menu.
- **Done** ends a session early and keeps the time you actually worked. **Switch** saves the current session and starts a recent task in one step.
- Rests start when you say so; phases never roll over on their own.
- Global shortcuts work from any app, and the timer stays accurate across sleep, wake, and system clock changes.

### Passive drift detection and Chrome tab awareness

- While you work, FocusBar records which app is in front and, for Chrome, which site and tab title.
- When you're on something you've marked Off Task, the menu bar flame turns from filled to outline and the panel says so ("Drifting on youtube.com"). It never sends a notification mid-session.
- The panel lists your open Chrome tabs with time spent on each this session. Click one to switch to it.
- Unlabeled apps and sites count as on task. Two minutes without input counts as reading, not drifting.

### Session story and Insights

- After each session, a recap shows time on task, focus %, drift time, and app switches. Mark each app or site On or Off for that task, and FocusBar applies those labels next time.
- **Insights › Sessions** tells each session as a short story: a verdict ("Deep focus"), a one-paragraph summary, four key numbers, and a timeline showing exactly when you drifted.
- **Insights › Progress** charts focused minutes per day and your focus score trend, with a streak calendar and achievements.

### Streaks and XP

- XP for completed sessions and on-task minutes, with a bonus for sessions at 90%+ focus.
- Daily goal, day streaks with streak freezes for missed days, levels, personal bests, and achievements.
- Rewards appear when a session ends. Nothing animates or interrupts while you're working.

<details>
<summary>How scoring works</summary>

| | |
|---|---|
| Completed session | Up to +10 XP (full value at 25 min) |
| On-task minutes | +1 XP each. Time marked Off Task and screen-off time don't count. |
| Clean session | +10 XP at 90%+ focus over at least 10 minutes |
| Streak bonus | ×1.1 at 3 days, ×1.2 at 7+ days |
| Levels | 100 XP to level 2, then each level costs 50 XP more |
| Streak | Any finished work session counts for the day. Every 7-day streak earns a freeze (hold up to 2) that covers a missed day automatically, but only if it can save the whole gap. |

Sessions shorter than 5 minutes don't earn XP or count toward the goal.

</details>

### Private by default

- No account, no network access, no telemetry. Data is stored locally on your Mac.
- Websites are stored as domain and tab title only, never full URLs.
- Activity tracking is off until you turn it on.

## Screenshots

| | |
|:---:|:---:|
| <img src="assets/screenshots/panel-focusing-light.png" width="300" alt="Menu bar panel during a focus session"> | <img src="assets/screenshots/panel-drifting-dark.png" width="300" alt="Menu bar panel in dark mode while drifting"> |
| Focusing, with live site and focus % | Drifting (dark mode) |
| <img src="assets/screenshots/recap-light.png" width="420" alt="Post-session recap with XP breakdown and On/Off labels"> | <img src="assets/screenshots/insights-progress-dark.png" width="420" alt="Insights Progress view in dark mode with charts, streak calendar and achievements"> |
| Post-session recap | Insights › Progress (dark mode) |

## Quick start

### Requirements

- macOS 14 Sonoma or later
- Swift 5.9 or later: Xcode, or just the Command Line Tools (`xcode-select --install`)

### Build from source

```sh
git clone https://github.com/sanjaybaskaran01/FocusBar.git
cd FocusBar

swift test                   # run the TimerCore test suite
bash scripts/build-app.sh    # build a release FocusBar.app in the project root
open FocusBar.app
```

`scripts/build-app.sh` runs `swift build -c release`, assembles the `.app` bundle with `Info.plist` and the icon, and signs it ad hoc. To keep it around, drag `FocusBar.app` into `/Applications`.

### Using it

1. Click the flame in the menu bar. The first time, pick a daily goal and choose whether to track apps and tabs.
2. Type a task and press Return, or click **Start Work**.
3. When the session ends, label anything that pulled you off task in the recap.

| Shortcut | Action |
|---|---|
| ⌃⌥⌘ Return | Start, pause, resume, or start the next phase |
| ⌃⌥⌘ → | Skip rest |

### Signing and Chrome permission

The build is signed ad hoc, not with a Developer ID, and isn't notarized. Because you built it yourself, macOS runs it without a Gatekeeper prompt.

To see Chrome tabs, open Chrome and click **Connect Chrome** in the panel. macOS asks once whether FocusBar may control Google Chrome. You can change this later in **System Settings › Privacy & Security › Automation**. macOS ties that permission to the app's signature, so after a rebuild you may need to click **Connect Chrome** again.

## Privacy and data model

Everything stays on your Mac. FocusBar makes no network requests.

| File | Contents |
|---|---|
| `UserDefaults` (`com.local.focusbar`) | Timer state, current task name, and settings. |
| `~/Library/Application Support/FocusBar/activity.json` | Task names, app names, website domains and Chrome tab titles, times, app switches, and your On/Off labels. Kept for 30 days or 100 sessions. Optional and off by default. |
| `~/Library/Application Support/FocusBar/progress.json` | XP, streak days, achievements, and the last 50 session results (task names are cleared when you clear activity history). Clearing activity history doesn't remove earned progress. |

The two JSON files are created with owner-only permissions.

- **Never stored:** full URLs, paths, query strings, typed text, screenshots, or browsing history.
- **Incognito:** private Chrome windows are recorded only as "Private Window", with no site or title.
- **Chrome access:** read through Apple Events only while a tracked work session is running and Chrome is in front (about every 3 seconds), plus once when you open the panel to list tabs. FocusBar never launches Chrome or asks for access on its own.
- **No telemetry:** no analytics, crash reporting, or update checks.

## Architecture

FocusBar is a Swift package with two modules:

- **`TimerCore`**: pure logic with no UI imports. The timer state machine, clock-change recovery, activity scoring, session summaries, and the XP/streak rules, covered by XCTest.
- **`FocusBar`**: the AppKit + SwiftUI app. Menu bar item, panel, recap, Insights, Settings, system integrations (hot keys, login item, notifications), and the Chrome bridge.

```
Sources/
├── TimerCore/       Session, Activity, Progress, MenuBarDisplay
└── FocusBar/        models, menu bar controller, views, design system
Tests/
└── TimerCoreTests/  sessions, clock recovery, activity, web activity, progress, menu bar display
scripts/
├── build-app.sh     release build → signed FocusBar.app
└── make-icon.sh     Resources/AppIcon-1024.png → AppIcon.icns
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how deadlines and clock recovery work, how drift is measured, and why there are no dependencies.

## License

[MIT](LICENSE) © 2026 Sanjay Kumar Baskaran
