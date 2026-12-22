// Windows (desktop) switches. Everything Windows-specific in the Dart code
// asks these helpers, so Android never takes a desktop branch.
import 'dart:io';

import 'package:flutter/widgets.dart';

/// Test hook: forces the desktop (Windows) code paths on any host.
@visibleForTesting
bool? debugDesktopOverride;

/// True on Windows (or when a test forces it).
bool get isWindowsDesktop => debugDesktopOverride ?? Platform.isWindows;

/// Width from which the Windows desktop layout (sidebar + table) is used.
const double kDesktopWideMin = 900;

/// True when the desktop layout applies: Windows and a wide window.
bool useDesktopLayout(BuildContext context) =>
    isWindowsDesktop && MediaQuery.sizeOf(context).width >= kDesktopWideMin;
