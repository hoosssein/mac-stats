# Mac Stats

A macOS menu bar system monitor (CPU, memory, network, GPU, disk I/O, disk usage). Swift, AppKit + SwiftUI.

## Source of truth

`docs/kb/` is the knowledge base. Read `docs/kb/README.md` first.
Code must match `docs/kb/product-spec.md` and `docs/kb/configuration.md`.
When you change behavior or a default, update the KB page in the same change.

## Layout

| Path | Layer | Notes |
| --- | --- | --- |
| `Sources/StatsCore/` | model / domain | Foundation only. Must build and test on Linux too. No AppKit, IOKit or Darwin-only calls. |
| `Sources/StatsKit/` | data | Collectors, sampler, SQLite history. macOS only (`#if os(macOS)` around Darwin code). |
| `Sources/MacStats/` | UI | App entry, status items, panels, SwiftUI views, settings. |
| `Tests/StatsCoreTests/` | tests | XCTest. |
| `scripts/bundle.sh` | build | Wraps the release binary into `Mac Stats.app` and zips it. |
| `.github/workflows/` | CI | `ci.yml` (every push), `release.yml` (tags `v*`). |

## Commands

```bash
swift build                      # debug build (macOS: all targets; Linux: StatsCore + tests only)
swift test                       # runs StatsCoreTests
swift build -c release --triple arm64-apple-macosx14.0
scripts/bundle.sh 0.1.0          # creates build/Mac Stats.app and build/MacStats-0.1.0.zip (macOS only)
MACSTATS_SELFTEST=/tmp/selftest.txt "build/Mac Stats.app/Contents/MacOS/MacStats"   # UI smoke test (macOS)
log show --last 30m --info --predicate 'subsystem == "app.macstats.MacStats"'      # app logs
```

On Linux, build only the core: `swift build --target StatsCore` and `swift test`.

## Conventions

- Keep `StatsCore` pure: deterministic, testable, no I/O except `ConfigStore` file reads and writes.
- Collectors never throw to the UI. On failure they return `nil` and the UI shows "Not available on this Mac".
- Per-app GPU runs only while its panel is open. `nettop` runs only while per-app network tracking is on
  (`docs/kb/product-spec.md` section 12.1): menus or the Network Activity window open, a short time after, or high activity.
- A hidden item shows itself in the menu bar while busy (`docs/kb/product-spec.md` section 2.4). Busy rules live in
  `Sources/StatsCore/Busy/` (model layer); keep them testable there, not in the UI.
- Ranked "top" lists keep a stable order and color live numbers green → red (`docs/kb/product-spec.md` section 5.1).
  Never re-sort them on every refresh.
- No App Sandbox. The only network request is the Public IP lookup (`docs/kb/product-spec.md` section 5.2): HTTPS to
  Cloudflare 1.1.1.1 (ipify as backup), only when the Public IP panel opens or "Check again" is clicked, and never when
  the setting is Off. Add no other network calls. Never log the address.
- Use base-1000 units unless the user setting says otherwise.
- Write user-facing text in short, plain sentences. Match the wording in the wireframe.

## Pitfalls

- `proc_pid_rusage` fails for processes owned by other users. Do not log every failure.
- `getifaddrs` byte counters are 32-bit and wrap; use `NET_RT_IFLIST2`.
- Swift Charts gets slow above a few hundred points; always downsample to ≤ 300.
- Menu bar images must be redrawn when the menu bar appearance changes.
- There is no Xcode project. Do not add one; use SwiftPM.
- A panel that is 0 × 0 looks like "nothing happens on click". Two causes seen so far: `NSHostingView.sizingOptions = []`
  (fitting size is zero) and applying a zero size reported before SwiftUI lays out. Keep `.intrinsicContentSize`, size the
  window from `PanelHostingView`'s intrinsic size, and ignore sizes under 10 pt. CI's UI smoke test catches this.
- Log only app internals. Mark values `privacy: .public` only when they hold no personal data.
