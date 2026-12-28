// App localization: Persian (source language, default), English, Arabic and
// Simplified Chinese. UI strings are written in Persian in the code and looked
// up in [kTranslations] (lib/l10n/translations.dart) for the other languages.
// Placeholders use `{name}` and are filled from the args map.
import 'dart:ui' show Locale, TextDirection;

import 'translations.dart';

enum AppLang { fa, en, ar, zh }

extension AppLangX on AppLang {
  /// Native name shown in the language picker.
  String get nativeName => switch (this) {
        AppLang.fa => 'فارسی',
        AppLang.en => 'English',
        AppLang.ar => 'العربية',
        AppLang.zh => '简体中文',
      };
  bool get rtl => this == AppLang.fa || this == AppLang.ar;
  TextDirection get direction => rtl ? TextDirection.rtl : TextDirection.ltr;
  Locale get locale => switch (this) {
        AppLang.zh => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
        _ => Locale(name),
      };
}

// v2.0: single default source — AppSettings.language defaults to 'en', so the
// fallback here must match (a code that isn't fa/en/ar/zh means "default app").
AppLang langFromCode(String? code) => AppLang.values.firstWhere((l) => l.name == code, orElse: () => AppLang.en);

class L10n {
  L10n._();
  static AppLang lang = AppLang.fa;
  static bool get rtl => lang.rtl;
  static TextDirection get direction => lang.direction;
}

/// Translates a Persian source string into the current language.
String tr(String fa, [Map<String, Object?>? args]) {
  var s = fa;
  if (L10n.lang != AppLang.fa) {
    final t = kTranslations[fa];
    if (t != null) {
      s = switch (L10n.lang) { AppLang.en => t[0], AppLang.ar => t[1], AppLang.zh => t[2], AppLang.fa => fa };
    }
  }
  if (args != null) {
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  }
  return s;
}

/// True when [fa] has a translation (used by tests to check coverage).
bool hasTranslation(String fa) => kTranslations.containsKey(fa);
