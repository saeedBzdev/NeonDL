// v1.8.0 — "Refresh link" (like 1DM+): give an unfinished download a new URL
// for the same file (a fresh signed / expiring link) and keep the bytes that
// are already on disk. Pure Dart: no Flutter imports, so plain tests run it.
//
// - [refreshSupported]      which tasks can take a new link (HTTP(S) only).
// - [evaluateRefresh]       compares the probe of the new URL with the task.
// - [isLinkExpiredError]    error → "Link expired" classification.
// - [looksLikeHtmlSwap]     server answered with a web page instead of the file.
// - [findRefreshCandidate]  auto-match a newly added link to an unfinished task.
// The manager applies a decision with DownloadManager.refreshLink().
import 'engine.dart';
import 'models.dart';

/// HTTP statuses that mean "this link no longer works" (signed URL expired,
/// session cookie gone, file moved). 5xx / 429 are transient and retried.
const kExpiredStatuses = {401, 403, 404, 410};

/// Error texts used by file hosts / CDNs / object stores for dead links.
final _expiredText = RegExp(
  r'expired|expire[sd]?\b|link (is )?(invalid|dead|no longer)|invalid (link|token|signature)|'
  r'signature (does not match|expired|mismatch)|request has expired|access ?denied|token (expired|invalid)|'
  r'forbidden|not found|\bgone\b|unauthori[sz]ed|server returned a web page|server file size changed',
  caseSensitive: false,
);

/// True when a failure looks like an expired / dead link rather than a
/// network hiccup. [status] is the HTTP status when known (0 otherwise).
bool isLinkExpiredError(int status, String message) {
  if (kExpiredStatuses.contains(status)) return true;
  final m = RegExp(r'\bHTTP (\d{3})\b').firstMatch(message);
  if (m != null && kExpiredStatuses.contains(int.parse(m[1]!))) return true;
  return _expiredText.hasMatch(message);
}

/// Classifies an exception thrown by a download run.
bool isExpiredFailure(Object e) {
  if (e is DownloadError) return e.expired || isLinkExpiredError(e.status, e.message);
  return false;
}

const _htmlExts = {'htm', 'html', 'xhtml', 'shtml', 'mht', 'mhtml', 'php', 'asp', 'aspx', 'jsp'};

/// True when the server sends an HTML page for a file that is not a web page
/// itself — the classic "your link expired, please log in" landing page.
bool looksLikeHtmlSwap(String fileName, String? contentType) {
  final ct = (contentType ?? '').toLowerCase();
  if (!ct.contains('text/html') && !ct.contains('application/xhtml')) return false;
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  return !_htmlExts.contains(ext);
}

/// Only plain HTTP(S) downloads can swap their URL and keep their parts.
/// FTP, HLS and torrents are refused with "not supported for this type".
bool refreshSupported(DownloadTask t) => t.kind == TaskKind.http && t.status != TaskStatus.completed;

/// Unfinished = anything that is not completed (failed, paused, queued,
/// running, scheduled, waiting).
bool isUnfinished(DownloadTask t) => t.status != TaskStatus.completed;

enum RefreshVerdict {
  /// Same size, same (or unknown) validators: keep parts and resume.
  ok,
  /// Same size but ETag / Last-Modified differ: may be another file version.
  /// Allowed after a warning.
  validatorsChanged,
  /// The new link (or the old task) has no known size: only start over.
  sizeUnknown,
  /// The new link points to a file of another size: only start over.
  sizeMismatch,
  /// The new server can't resume (no Range) or the task never could:
  /// only start over.
  noResume,
  /// The new link answered with an HTML page instead of the file.
  htmlPage,
  /// The new link answered with an HTTP error (>= 400).
  httpError,
  /// FTP / HLS / torrent / completed.
  notSupported,
}

class RefreshCheck {
  final RefreshVerdict verdict;
  final ProbeResult? probe;
  const RefreshCheck(this.verdict, [this.probe]);

  /// Already downloaded parts can be kept (resume with the new URL).
  bool get canKeep => verdict == RefreshVerdict.ok || verdict == RefreshVerdict.validatorsChanged;

  /// "Start over with new link" is possible (the new link works at all).
  bool get canStartOver =>
      probe != null &&
      verdict != RefreshVerdict.httpError &&
      verdict != RefreshVerdict.notSupported &&
      verdict != RefreshVerdict.htmlPage;

  /// Show a warning (yellow) even though keeping is allowed.
  bool get warn => verdict == RefreshVerdict.validatorsChanged;
}

/// Compares the probe of the new URL with the existing task [t].
RefreshCheck evaluateRefresh(DownloadTask t, ProbeResult p) {
  if (!refreshSupported(t)) return RefreshCheck(RefreshVerdict.notSupported, p);
  if (p.statusCode >= 400) return RefreshCheck(RefreshVerdict.httpError, p);
  if (p.isHls) return RefreshCheck(RefreshVerdict.notSupported, p);
  if (looksLikeHtmlSwap(t.fileName, p.contentType)) return RefreshCheck(RefreshVerdict.htmlPage, p);
  if (t.totalBytes <= 0 || p.total <= 0) return RefreshCheck(RefreshVerdict.sizeUnknown, p);
  if (p.total != t.totalBytes) return RefreshCheck(RefreshVerdict.sizeMismatch, p);
  if (!p.resumable || !t.resumable) return RefreshCheck(RefreshVerdict.noResume, p);
  bool differs(String? a, String? b) => a != null && b != null && a.trim() != b.trim();
  if (differs(t.etag, p.etag) || differs(t.lastModified, p.lastModified)) {
    return RefreshCheck(RefreshVerdict.validatorsChanged, p);
  }
  return RefreshCheck(RefreshVerdict.ok, p);
}

/// Strips a " (2)" style duplicate suffix NeonDL adds when a name is taken,
/// and compares case-insensitively.
String _normName(String n) {
  final s = n.trim().toLowerCase();
  final m = RegExp(r'^(.*?) \(\d+\)(\.[^.]*)?$').firstMatch(s);
  if (m != null) return '${m[1]}${m[2] ?? ''}';
  return s;
}

/// Auto-match (v1.8): a newly added link whose file name + size match an
/// unfinished HTTP download with data on disk. Returns the best candidate
/// (most bytes downloaded) or null. [url] is ignored when it equals the
/// task's own URL (that's a duplicate, not a refresh).
DownloadTask? findRefreshCandidate(Iterable<DownloadTask> tasks, {required String fileName, required int size, String? url}) {
  if (size <= 0 || fileName.trim().isEmpty) return null;
  final want = _normName(fileName);
  DownloadTask? best;
  for (final t in tasks) {
    if (!refreshSupported(t)) continue;
    if (t.totalBytes != size || t.downloadedBytes <= 0) continue;
    if (url != null && t.url == url) continue;
    if (_normName(t.fileName) != want) continue;
    if (best == null || t.downloadedBytes > best.downloadedBytes) best = t;
  }
  return best;
}
