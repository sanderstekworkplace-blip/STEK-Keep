import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/updates.dart';

void main() {
  test('the build Keep reports is the one pubspec.yaml releases', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version: '));
    expect(line.trim(), 'version: $keepVersion+$keepBuild');
    expect(
      File('PRODUCT-VERSION.md').readAsLinesSync().first.trim(),
      '# Keep — $keepStage $keepVersion',
    );
  });

  test('a release record is read and anything else is refused', () {
    final next = parseRelease({
      'version': '9.0.1',
      'stage': 'RC',
      'build': keepBuild + 1,
      'sourceRevision': 'ignored',
      'files': [],
    });
    expect(releaseName(next), 'Keep RC 9.0.1');
    expect(newer(next), isTrue);
    expect(
      newer((stage: keepStage, version: keepVersion, build: keepBuild)),
      isFalse,
    );
    expect(newer((stage: 'RC', version: '0.9.0', build: 1)), isFalse);
    for (final bad in <Object?>[
      null,
      'RC 1.0.0',
      {'version': '1.0', 'stage': 'RC', 'build': 5},
      {'version': '1.0.0', 'stage': 'RC', 'build': '5'},
      {'version': '1.0.0', 'stage': 'RC 2', 'build': 5},
      {'version': '1.0.0/../x', 'stage': 'RC', 'build': 5},
      {'version': '1.0.0', 'stage': 'RC', 'build': 0},
      {'version': '1.0.0', 'build': 5},
    ]) {
      expect(() => parseRelease(bad), throwsFormatException, reason: '$bad');
    }
  });

  test('the Android download is the named release file', () {
    expect(
      apkLink((stage: 'RC', version: '1.2.3', build: 9)),
      'https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/download/v1.2.3/Keep-RC-1.2.3-Android-arm64.apk',
    );
  });
}
