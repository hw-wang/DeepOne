// English preview support was removed together with the English localizations
// (commit 5d50018ef: 只保留中文). The helpers stay as no-ops so the shared test
// config (`test/flutter_test_config.dart`) still compiles.

import 'package:flutter/widgets.dart';

/// English previews no longer exist.
bool get englishPreview => false;

void setUpEnglishPreview() {}

/// [child] unchanged: the app is Chinese-only now.
Widget inEnglish(Widget child) => child;
