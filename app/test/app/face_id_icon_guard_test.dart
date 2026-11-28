import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Один источник значка Face ID: нарисованный `FaceIdIcon` (`lib/app/brand/face_id_icon.dart`). Системных значков лица (`Icons.face*`,
// `Icons.fingerprint`) и файлов-картинок значка в `lib/` быть не должно, кроме явно разрешённых (сейчас таких нет).

const Map<String, String> _allowed = {};

final RegExp _systemFaceIcon = RegExp(
  r'Icons\.(face\w*|fingerprint\w*|sentiment\w*|tag_faces\w*)',
);

String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

void main() {
  test('положительный контроль: охрана видит системные значки лица', () {
    expect(
      _systemFaceIcon.hasMatch('Icon(Icons.face_unlock_outlined)'),
      isTrue,
    );
    expect(_systemFaceIcon.hasMatch('Icon(Icons.face)'), isTrue);
    expect(_systemFaceIcon.hasMatch('Icon(Icons.fingerprint)'), isTrue);
    expect(_systemFaceIcon.hasMatch('FaceIdIcon(size: 56)'), isFalse);
    expect(_systemFaceIcon.hasMatch(_code('// Icons.face_unlock')), isFalse);
  });

  test('в lib нет системных значков лица, кроме разрешённых', () {
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (_allowed.containsKey(f.path)) continue;
      if (_systemFaceIcon.hasMatch(_code(f.readAsStringSync()))) {
        found.add(f.path);
      }
    }
    expect(found, isEmpty, reason: 'заменить на FaceIdIcon: $found');
  });

  test('экран «Включить Face ID?» рисует тот же FaceIdIcon', () {
    final text = File('lib/features/auth/ui/pin_setup_screens.dart')
        .readAsStringSync();
    expect(text, contains('FaceIdIcon('));
    expect(text, contains("import '../../../app/brand/face_id_icon.dart';"));
  });

  test('в ассетах приложения нет картинок значка Face ID', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.toLowerCase(), isNot(contains('face_id')));
    expect(pubspec.toLowerCase(), isNot(contains('faceid')));
  });
}
