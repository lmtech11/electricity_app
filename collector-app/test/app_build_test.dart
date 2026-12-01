import 'dart:io';

import 'package:collector_app/services/update_check.dart';
import 'package:collector_app/utils/app_build.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the build constants match pubspec.yaml, so the update check compares the real build', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final v = line.substring('version:'.length).trim();
    expect(v, '$kAppVersion+$kAppBuild',
        reason: 'update lib/utils/app_build.dart together with the version in pubspec.yaml');
  });

  test('a newer published build is offered, the same or older is not', () {
    final v = PublishedVersion.parse('{"collector":{"build":9,"version":"1.0.8","url":"/downloads/collector-app.apk"}}', 'http://srv:3000')!;
    expect(v.url, 'http://srv:3000/downloads/collector-app.apk');
    expect(v.isNewerThan(8), isTrue);
    expect(v.isNewerThan(9), isFalse);
    expect(v.isNewerThan(10), isFalse);
  });

  test('a broken or missing version file never blocks the app', () {
    expect(PublishedVersion.parse('not json', 'http://srv'), isNull);
    expect(PublishedVersion.parse('{}', 'http://srv'), isNull);
    expect(PublishedVersion.parse('{"collector":{}}', 'http://srv'), isNull);
  });
}
