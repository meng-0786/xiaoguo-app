import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:duanju_app/module_export_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('batch module export bundles several single-module zips', () {
    final inner = ZipEncoder().encodeBytes(
      Archive()..add(ArchiveFile.bytes('manifest.json', utf8.encode('{}'))),
    );
    final bundle = buildModuleExportBundle([
      (fileName: '甲-1.0.zip', bytes: inner),
      (fileName: '乙-2.0.zip', bytes: inner),
    ]);

    final outer = ZipDecoder().decodeBytes(bundle);
    expect(outer.files.map((file) => file.name), ['甲-1.0.zip', '乙-2.0.zip']);
    for (final file in outer.files) {
      final decoded = ZipDecoder().decodeBytes(file.content);
      expect(decoded.files.single.name, 'manifest.json');
    }
  });

  test('batch module export avoids duplicate outer names', () {
    final bundle = buildModuleExportBundle([
      (fileName: 'same.zip', bytes: const [1]),
      (fileName: 'same.zip', bytes: const [2]),
    ]);
    expect(ZipDecoder().decodeBytes(bundle).files.map((file) => file.name), [
      'same.zip',
      'same (2).zip',
    ]);
  });
}
