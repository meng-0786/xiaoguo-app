import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 把已经由原生导出的单个模块 zip 再打成一个外层 zip。
/// 导入端 `expandModuleArchive` 会识别这种“zip 套 zip”并逐个解出模块。
Uint8List buildModuleExportBundle(
  List<({String fileName, List<int> bytes})> files,
) {
  if (files.isEmpty) {
    throw ArgumentError.value(files, 'files', '至少需要一个模块');
  }
  final archive = Archive();
  final used = <String, int>{};
  for (final file in files) {
    var name = file.fileName.trim();
    if (name.isEmpty) name = 'module.zip';
    final index = used[name] ?? 0;
    used[name] = index + 1;
    if (index > 0) {
      final dot = name.toLowerCase().endsWith('.zip')
          ? name.length - 4
          : name.length;
      name = '${name.substring(0, dot)} (${index + 1})${name.substring(dot)}';
    }
    archive.add(ArchiveFile.bytes(name, file.bytes));
  }
  return ZipEncoder().encodeBytes(archive);
}
