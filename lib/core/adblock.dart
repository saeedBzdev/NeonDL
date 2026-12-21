// Host-based ad blocking for the built-in browser (v1.9).
//
// The block list is a set of host names: the bundled asset
// (assets/adblock/hosts.txt, derived from the AdAway list, CC BY 3.0), or a
// downloaded update of it, plus [kExtraAdHosts] (common web ad / pop-under
// networks that a mobile-app list misses). A host is blocked when it or one of
// its parent domains is listed. First-party requests (same site as the page)
// are never blocked, so visiting a listed site directly still works.
//
// Pure Dart; the Android WebView applies the same rules natively
// (AdBlockWeb.kt) for sub-resource requests, and BrowserPage uses
// [shouldBlockNavigation] for pop-ups / redirects to ad hosts.

/// Where "Update list" downloads a fresh copy (hosts-file format).
const kAdBlockUpdateUrl = 'https://adaway.org/hosts.txt';

/// Web ad / pop-under networks added to every list (well known domains).
const kExtraAdHosts = <String>{
  'doubleclick.net',
  'googlesyndication.com',
  'googleadservices.com',
  'adservice.google.com',
  'adnxs.com',
  'adsrvr.org',
  'amazon-adsystem.com',
  'criteo.com',
  'criteo.net',
  'taboola.com',
  'outbrain.com',
  'revcontent.com',
  'mgid.com',
  'popads.net',
  'popcash.net',
  'propellerads.com',
  'propellerclick.com',
  'onclickads.net',
  'exoclick.com',
  'exosrv.com',
  'adsterra.com',
  'juicyads.com',
  'trafficjunky.net',
  'hilltopads.net',
  'clickadu.com',
  'adcash.com',
  'a-ads.com',
  'pubmatic.com',
  'rubiconproject.com',
  'openx.net',
  'casalemedia.com',
  'smartadserver.com',
  'moatads.com',
  'adform.net',
  'zedo.com',
  'yektanet.com',
  'adivery.com',
  'mediaad.org',
  'sabavision.com',
  'tapsell.ir',
  'anetwork.ir',
};

final _hostRe = RegExp(r'^[a-z0-9_-]+(\.[a-z0-9_-]+)+$');

/// Parses a block list. Accepts hosts-file lines (`0.0.0.0 ads.example.com`),
/// AdBlock network rules for whole domains (`||ads.example.com^`, optionally
/// with `$third-party` and similar options) and plain host names. Comments
/// (`#`, `!`), cosmetic rules, exceptions (`@@`) and rules with paths are
/// ignored. Returns lower-case host names.
Set<String> parseBlockList(String text) {
  final out = <String>{};
  for (var line in text.split('\n')) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!') || line.startsWith('[') || line.startsWith('@@')) {
      continue;
    }
    if (line.contains('##') || line.contains('#@#') || line.contains('#?#')) continue;
    String host;
    if (line.startsWith('||')) {
      var r = line.substring(2);
      final opt = r.indexOf(r'$');
      if (opt >= 0) r = r.substring(0, opt);
      if (r.endsWith('^')) r = r.substring(0, r.length - 1);
      if (r.contains('/') || r.contains('*') || r.contains('^')) continue;
      host = r;
    } else {
      final hash = line.indexOf('#');
      if (hash >= 0) line = line.substring(0, hash).trim();
      final parts = line.split(RegExp(r'\s+'));
      host = parts.length >= 2 ? parts[1] : parts[0];
    }
    host = host.toLowerCase();
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host == 'localhost' || host == 'localhost.localdomain' || host == 'broadcasthost' || host.endsWith('.local')) continue;
    if (!_hostRe.hasMatch(host)) continue;
    out.add(host);
  }
  return out;
}

/// True when [host] or one of its parent domains is in [list] (a bare
/// top-level domain never matches).
bool hostBlocked(String host, Set<String> list) {
  var h = host.toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  while (h.contains('.')) {
    if (list.contains(h)) return true;
    h = h.substring(h.indexOf('.') + 1);
  }
  return false;
}

const _secondLevel = {'co', 'com', 'net', 'org', 'gov', 'ac', 'edu', 'ne', 'or', 'go', 'sch', 'id'};

/// Approximate registrable domain ("site"): the last two labels, or three for
/// country second-level domains like `co.uk` / `ac.ir` / `com.cn`.
String siteOf(String host) {
  final l = host.toLowerCase().split('.').where((s) => s.isNotEmpty).toList();
  if (l.length <= 2) return l.join('.');
  final tld = l.last, sld = l[l.length - 2];
  if (tld.length == 2 && _secondLevel.contains(sld)) return l.sublist(l.length - 3).join('.');
  return l.sublist(l.length - 2).join('.');
}

/// True when [a] and [b] belong to the same site (first-party).
bool sameSite(String a, String b) => a.isNotEmpty && b.isNotEmpty && siteOf(a) == siteOf(b);

/// Sub-resource / pop-up check: block [url] when its host is listed and it is
/// not first-party for the page at [pageUrl].
bool shouldBlockUrl(String url, String pageUrl, Set<String> list) {
  final u = Uri.tryParse(url);
  if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) return false;
  final page = Uri.tryParse(pageUrl)?.host ?? '';
  if (sameSite(u.host, page)) return false;
  return hostBlocked(u.host, list);
}

/// Main-frame navigation check for the browser: a page (redirect, pop-up or
/// pop-under) that sends the tab to an ad host is blocked. A navigation the
/// user typed / opened from the address bar never comes through here.
bool shouldBlockNavigation(String url, String currentPage, Set<String> list) => shouldBlockUrl(url, currentPage, list);

/// CSS that hides common ad containers left empty by the network block.
const kAdBlockCosmeticCss = 'ins.adsbygoogle,[id^="google_ads_"],[id^="div-gpt-ad"],iframe[src*="doubleclick.net"],'
    'iframe[src*="googlesyndication"],[data-ad-slot],.adsbygoogle{display:none!important}';
