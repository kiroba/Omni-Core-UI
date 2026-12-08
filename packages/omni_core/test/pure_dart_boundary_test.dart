// omni_core must stay pure Dart: no Flutter, no Flutter plugins.
import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('no file under lib/ imports Flutter, dart:ui or a Flutter plugin', () {
    final banned = RegExp(r'''import\s+['"](package:(flutter|flutter_test|material_ui|sqflite|ota_update|path_provider)/|dart:ui)''');
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (banned.hasMatch(lines[i])) offenders.add('${f.path}:${i + 1}: ${lines[i].trim()}');
      }
    }
    expect(offenders, isEmpty);
  });

  test('pubspec depends on no Flutter SDK or plugin', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('sdk: flutter')));
    for (final p in ['material_ui', 'sqflite', 'ota_update']) {
      expect(pubspec, isNot(contains('$p:')));
    }
  });
}
