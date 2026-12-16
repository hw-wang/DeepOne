// What iOS calls things, and what it doesn't offer. Other platforms keep their wording.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/image_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a refused save asks for Photos on iOS', (tester) async {
    expect(gallerySaveErrorText('permission'), appL10n.iosPhotosDenied);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a refused save asks for storage on Android', (tester) async {
    expect(gallerySaveErrorText('permission'), appL10n.chatImageStorageDenied);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
