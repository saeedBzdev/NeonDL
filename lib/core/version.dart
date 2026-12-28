// App version shown in the UI (About page). Must match `version:` in
// pubspec.yaml (test/about_page_test.dart checks it). On Android the About page
// prefers the installed package's versionName/versionCode (channel
// `neondl/system`, method `appVersion`) and falls back to these constants.
const kAppVersion = '2.0.0';
const kAppBuild = 14;

/// "2.0" — used by the drawer label.
String get kAppMajorMinor => kAppVersion.split('.').take(2).join('.');
