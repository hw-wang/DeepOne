// A skill the app stopped shipping (dsh-go-guide) is removed from the engine's
// skills folder on launch, but a folder the person took over is left alone.

import 'dart:io';

import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late Directory root;
  setUp(() => root = tempRootfs());
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  File skillFile() => File('${root.path}/root/.dsh/skills/dsh-go-guide/SKILL.md');

  test('removes the managed copy', () {
    skillFile()
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('---\n$uiSkillManagedMarker\nname: dsh-go-guide\n---\n');
    removeRetiredUiSkills(root);
    expect(skillFile().existsSync(), isFalse);
  });

  test('leaves a folder the person took over', () {
    skillFile()
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('---\nname: dsh-go-guide\n---\n');
    removeRetiredUiSkills(root);
    expect(skillFile().existsSync(), isTrue);
  });

  test('no skills folder: nothing to do', () {
    removeRetiredUiSkills(root);
    expect(Directory('${root.path}/root/.dsh/skills').existsSync(), isFalse);
  });
}
