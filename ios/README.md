# Periop Signal for iPhone

A native SwiftUI app for the feed at https://periopsignal.github.io/PeriopSignal/. It reads the same `posts.json`, caches it for offline reading, syncs saved posts through iCloud, ships a home/lock-screen widget with the latest landmark paper, and notifies when new papers land.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen); nothing in here needs a Mac to maintain. GitHub Actions builds, tests and screenshots the app on every change (`.github/workflows/ios-build.yml`) and `ios-release.yml` archives and uploads to TestFlight.

## Layout

| Path | What |
|---|---|
| `Shared/` | Model (`Post`, `Feed`), feed loader and cache, theme tokens, logo mark. Compiled into the app and the widget. |
| `PeriopSignal/App` | App entry, router (deep links `periopsignal://post/<id>`), app delegate (notifications, background refresh). |
| `PeriopSignal/Store` | `PostStore` (filters, related posts, guideline groups), `SavedStore` and `ReadStore` (iCloud key-value), `Preferences` (topics, alert time, text size), `SpeechPlayer` (listen, lock-screen controls), `SpotlightIndexer`, `Citations` (AMA, RIS, BibTeX), `NotificationManager`, `PushBridge` (Firebase topics, optional). |
| `PeriopSignal/Views` | Feed (Today card, filters), cards, deep dive (glance strip, related, cite and share menus), Guidelines tab, saved list, More (settings), onboarding, share image, mini player. |
| `PeriopSignalWidget/` | WidgetKit extension. |
| `Tests/` | Decoding, citation, society, and speech-text tests. |

## Notifications

Two layers. Background refresh posts a local notification when it finds new posts (no server), held until the reader's chosen time, skipped on quiet weekends, with a Sunday digest. When `GoogleService-Info.plist` is placed next to `Info.plist` and the Firebase package is added to `project.yml`, the app also subscribes to FCM topics: `new-posts` (readers following everything), `t-<topic>` for each chosen topic, and `weekly-digest`. The publishing workflow (`notify.yml`) sends one message per topic with a shared collapse id, so a reader gets one notification per update.

## Optional feed fields

`glance` (design, population, outcome, result), `title` and `citation` (from Crossref). The app and the website both show them; `tools/validate_posts.py` checks them.

## Account (1.14)

`Shared/AccountSync.swift` holds the sync rules and `PeriopSignal/Store/AccountStore.swift` the sign-in and requests, without the Firebase SDK. Nothing shows until `reference.json` has an `account` section; see `docs/ACCOUNTS.md`.
