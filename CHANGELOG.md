# Changelog

All notable changes to NeonDL (نئون دانلود). Versions follow `versionName (versionCode)`.

## [1.9.1] (13) — 2026-12-21

First public release of the 1.9 line (1.9.0 (12) was a test build only).

### Fixed
- **Browser crash fix**: opening the built-in browser closed the app in the 1.9.0 test build. The ad filter wrapped the
  WebView's chrome client with a type the WebView plugin refuses (it throws an error for anything but its own client).
  The pop-up filter now uses the plugin's own client type, every hook falls back to the normal browser (no blocking)
  on any failure instead of crashing, and nothing is hooked while the ad blocker is off.

### Added
- **Slow-part rescue** (Settings → Download, on by default): in a multi-part HTTP(S) download, when a connection finishes
  its part while another part is far behind (at least 1 MB left and its connection under half the average speed), the
  slow part's remaining range is split by speed and the free connection takes the tail, so both finish together. A
  stalled connection hands over almost all of its range. Splits are saved like any other part, so resume, Refresh link
  and the per-connection progress bar keep working.
- **Ad blocker in the built-in browser** (off by default; turn it on in Settings → Browser): a bundled host list (derived from the AdAway list, CC BY 3.0)
  plus common web ad / pop-under networks blocks ad and tracker requests on the page (Android 8+), pop-up windows that
  open without a tap, and pages that redirect the tab to an ad host. Links you tap (including ones that open a new
  window) still open, and first-party content is never blocked. The browser menu shows how many requests were blocked
  on the current page; Settings → Browser can **update the list** from the internet.
- **Desktop / mobile site** per browser tab (desktop User-Agent and wide viewport; the page reloads), and **dark web
  pages**: light pages are inverted to dark (images and videos keep their colours), already-dark pages are left alone.
- **Secure DNS (DoH)** for downloads (Settings → Network): Off / Cloudflare / Google / AdGuard / custom URL (RFC 8484).
  Host names of HTTP(S) downloads are resolved over HTTPS; TLS still checks the real host name (SNI + certificate) and
  any DoH failure falls back to the system DNS. With a proxy set, the proxy resolves names and DoH is not used.
- **Floating window** (Settings → Floating window, off by default): a small draggable card over other apps with the
  active downloads (progress and speed), **Pause all / Resume all** and **Add from clipboard**; the – button shrinks it
  to a dot (tap to expand, tap the card to open NeonDL). It asks for “Display over other apps” only when you turn it on,
  after explaining why, and hides while NeonDL itself is on screen.
- Translations for everything new in English, فارسی, العربية and 简体中文.

### Changed
- The multi-segment progress bar now moves smoothly between updates (animated only while downloading, nothing runs
  when paused or idle), with a neon glow on the parts that are moving, in all three styles.

### Windows (NeonDL-Setup-v1.9.1-x64.exe)
- The Windows build now has the 1.9 features that run on the shared code: **slow-part rescue**, **Secure DNS (DoH)**
  (Settings → Network), the **animated multi-segment progress bar** in the downloads table, and **dark web pages** in the
  built-in browser (WebView2).
- **Ad blocker** on Windows blocks pages that redirect the tab or open pop-ups to ad hosts and hides empty ad slots;
  per-request blocking of ads inside a page is Android-only (it needs the Android WebView filter).
- Android-only, hidden on Windows: the **floating window** (draws over other apps) and the per-tab **Desktop site**
  switch (WebView2 already loads the desktop site).

## [1.8.5] (11) — 2026-12-13

### Added
- **Update check**: NeonDL now checks GitHub for a newer release once a day at startup (silent when up to date
  or offline) and on demand from Settings / About (**Check for updates**). When a new version exists, a dialog
  shows it and the **Download** button opens the Neon Team Telegram channel
  ([@neonappsupdate](https://t.me/neonappsupdate)), where the APK is posted.
- **Backup & restore** (Settings → Update & backup): export downloads, settings and history to one JSON file
  (system save dialog), and import it back with **Merge** (keep current downloads, add the backup's) or
  **Replace**. Invalid files are rejected without changing anything; restored downloads come back paused.
- **HLS quality selection**: adding an `.m3u8` stream whose master playlist has several variants now asks which
  quality to download (resolution + bitrate, best preselected; variants needing a separate audio track are
  marked). The choice is stored on the download, so resume keeps the same quality.

### Changed
- Telegram channel moved: **[@neonappsupdate](https://t.me/neonappsupdate)** (Neon Team, all Neon apps) replaces
  @neondownloadupdate in the app and README. The old channel name stays in older changelog entries below.

## [1.8.0] (10) — 2026-12-07

### Added
- **Refresh link** (تازه‌سازی لینک), like 1DM+: give an unfinished download (failed, paused, queued or running) a
  new link and keep what is already downloaded. Available in the download details and in the item's long-press menu.
  The link field is pre-filled from the clipboard; NeonDL checks the new link first (same probe as a normal start) and
  compares the file size:
  - same size → **keep the downloaded parts and resume** with the new link (headers, cookies, Referer and User-Agent
    are kept unless you change them);
  - same size but another server version (ETag / Last-Modified) → a warning, still allowed;
  - unknown or different size, or no resume support → only **Start over with new link**.
  HTTP(S) downloads only; FTP, HLS and torrents show "not supported for this type".
- **"Link expired" detection**: when a download fails with HTTP 401/403/404/410, an "expired"-style error, or the
  server suddenly sends a web page or a file of another size, it is marked **Link expired** (instead of overwriting the
  file) and gets a **Refresh link** button in the list and in the failure notification.
- **Auto-match**: adding a link (share, clipboard, add window) whose file name and size match an unfinished download
  offers **Use as new link for the existing download** (keeps the MB already downloaded) or **Add as new download**.
- **Home-screen widget** (resizable, dark neon glass): number of active downloads, total speed, up to 3 active
  downloads with progress, and **Pause all / Resume all / Add** (Add opens the add window with the link from the
  clipboard). "No active downloads" when idle. Works while the app is closed.
- **Quick Settings tiles**: **NeonDL** (tap = Pause all / Resume all, shows whether anything is running, long-press
  opens the app) and **Add from clipboard**.
- Long-press on a download now opens a menu (Select, Refresh link, Pause/Resume, Details, Copy link, Delete);
  **Select** starts multi-selection as before.
- Translations for everything new in English, فارسی, العربية and 简体中文.

### Changed
- Release APKs are now built and signed by GitHub Actions (`.github/workflows/build.yml`) with the same signing key.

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
