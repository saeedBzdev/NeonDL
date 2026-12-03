# Changelog

All notable changes to NeonDL (نئون دانلود). Versions follow `versionName (versionCode)`.

## [1.7.0] (9) — 2026-12-03

### Added
- **Notifications settings** (اعلان‌ها, Settings → Notifications):
  - **Completion sound** on/off for finished (and failed) downloads.
  - **Choose notification sound**: pick any audio file as the completion sound; one tap restores the default sound.
  - **Vibrate on completion** on/off.
  - **Show download status on the lock screen**: when off, file name and percentage are hidden on the lock screen.
- Translations for the new settings in English, فارسی, العربية and 简体中文.

### Notes
- Defaults keep the previous behaviour (sound on, no vibration, details visible on the lock screen).
- A changed sound/vibration choice uses a new Android notification channel, so it applies immediately.

## [1.6.0] (8) — 2026-12-02

### Added
- **Smart download** (دانلود هوشمند, Settings → Download, on by default): the number of parts is chosen from the
  file size — < 5 MB → 1, 5–50 MB → 2, 50–200 MB → 4, 200 MB–1 GB → 8, > 1 GB → 16 — never above the
  "Max connections" setting, and 1 when the server has no Range support. Off = the fixed count as before.
  The add sheet shows the part count it will use.
- **Segmented progress bar**: a multi-part download shows one bar segment per connection actually used, each
  filling with its own part's progress (list and details sheet). Single-connection, unknown-size, HLS and torrent
  downloads keep the normal bar.
- Details sheet shows the connections actually used (and "smart").

### Changed
- Default app name is **NeonDL** (launcher label and titles); fresh installs start in **English**
  (a saved language choice is kept; فارسی / العربية / 简体中文 still available).
- Default connections: 8.
- User-Agent `NeonDL/1.6 (Linux; Android)` (saved built-in 1.0–1.5 UAs migrate).

### Fixed
- **Open** (باز کردن) on a finished download did nothing after the app's screen had been closed once. Opening now
  works every time, detects the type of files without an extension (e.g. "view"), offers the system chooser for
  unknown types, explains in a message when no app can open a file, and hands **APKs to the system installer**
  (asks for "Install unknown apps" if needed and continues afterwards).
- The **open icon** on a completed item opens the file directly instead of the details.
- **Sharing a link to NeonDL** opened the add window only the first time; now every share opens it — cold start,
  while the app is open or in the background, and the same link again.

## [1.5.1] (7) — 2026-12-01

### Added
- **About page** (درباره / About / حول التطبيق / 关于) at the bottom of the drawer: app card with version,
  developer (Saeed Bz), Telegram channel [@neondownloadupdate](https://t.me/neondownloadupdate), GitHub repository
  link and key-features list. Tap a link to open it (Telegram opens in the app when installed), long-press or the copy
  button to copy it.
- The version shown is read from the installed package (falls back to built-in constants).
- Telegram and GitHub brand icons drawn natively (no new dependencies).
- 18 new strings in fa/en/ar/zh; 13 new tests (117 total).

## [1.5.0] (6) — 2026-12-01

### Added
- New launcher icon: glass download arrow on a dark rounded tile.
- **Adaptive icon** for Android 8+ (no more white plate on Pixel/MIUI/One UI) with a **monochrome** layer for
  Android 13 themed icons; round legacy icons for API 25 launchers.
- Drawer header shows the new icon on a theme-adaptive card (all styles, light/dark).

### Fixed
- Status-bar notification icon is now a proper monochrome glyph (was a white blob).
- Drawer and app-bar titles ellipsize instead of overflowing on narrow screens / large text.
- Smaller drawer icon asset (217 KB → 37 KB).

## [1.4.0] (5) — 2026-11-30

### Added
- **Filter panel** (category + time, with counts) opened from the app bar, plus an active-filter strip.
- **Live search** in downloads.
- **One unified notification** while downloading: single download → its own bar with Pause/Cancel; several →
  aggregate progress with **Pause all / Resume all**.
- Shared plain text without a link opens the add sheet with the text as the link.

### Fixed
- Throttled notification updates no longer drop the final state; leftover rows are cleaned up.
- "Notifications are off" banner also checks the downloads channel.
- Shared `host:port/path` links get `https://` correctly; shared text capped at 2048 chars.
- Empty search result shows "No downloads match these filters" with a working "Clear filters".

## [1.3.0] (4) — 2026-11-30

### Added
- Category filter (All, Others, Archives, Programs, Video, Music, Images, Documents, Torrents).
- Time filter (Today, Yesterday, Week, Month, Year).
- "Notifications are off" banner with a shortcut to the app's notification settings.

### Fixed
- Selection only acts on visible (filtered) downloads.
- "Yesterday" is calendar-based (DST-safe); legacy downloads without a creation date handled.

## [1.2.0] (3) — not released as an APK

- **FTP downloads** (PASV/EPSV, resume, login), **Basic auth**, **network mode** (Wi‑Fi only / Wi‑Fi + mobile),
  automatic http→https upgrade with fallback, **multi-tab browser**.
- 16 robustness fixes (FTP resume/NAT/errors, CRLF-injection guard, tab disposal, translations).

## [1.1.0] (2) — 2026-11-29

### Added
- **4 languages**: فارسی (default), English, العربية, 简体中文 — RTL/LTR, localized digits, Jalali dates for Persian.
- **Notifications** per download (progress, speed, ETA, Pause/Resume/Cancel), completion (tap to open) and failure (Retry).
- **User-Agent presets** (Chrome, Safari, Firefox, Edge, Opera, Samsung Internet, custom).
- **Themes**: Neon Dark, Material You (dynamic colour), Liquid Glass; 18 backgrounds incl. AMOLED and gradients.
- New home with a floating glass dock (All · In progress · + · Completed · Failed).
- **Import links from a text file**.

## [1.0.0] (1) — 2026-11-29

First release.
- Multi-segment HTTP/HTTPS downloads with resume, queue, speed limit and scheduler.
- HLS (m3u8) stream downloads and torrent/magnet support (experimental, pure Dart).
- Built-in browser with file detection, link extractor and web archive.
- Remote server to send links from a computer, analytics, HTTP/SOCKS5 proxy, checksum and duplicate detection.
- Neon dark UI in Persian.
