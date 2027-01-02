import 'dart:convert';
import 'dart:typed_data';

import 'package:duanju_app/module_share_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('模块分享文本：gzip+base64url 可往返还原原始 ZIP', () {
    final zip = Uint8List.fromList(
      List.generate(4096, (index) => (index * 37 + 11) % 256),
    );
    final payload = encodeModuleSharePayload(zip);
    expect(payload, startsWith(moduleSharePayloadPrefix));
    expect(utf8.encode(payload).length, lessThanOrEqualTo(256 * 1024));
    final restored = decodeModuleSharePayload(' \n$payload \n');
    expect(restored, equals(zip));
  });

  test('模块分享文本：旧分享文字/普通链接不是我们的分享文本', () {
    expect(decodeModuleSharePayload('【小果影视站源分享】\n名称：测试'), isNull);
    expect(decodeModuleSharePayload('https://example.com/a.zip'), isNull);
  });

  test('模块分享文本：损坏的 base64/gzip 会明确报错', () {
    expect(
      () => decodeModuleSharePayload('$moduleSharePayloadPrefix@@@'),
      throwsFormatException,
    );
    expect(
      () => decodeModuleSharePayload('${moduleSharePayloadPrefix}YWJjZA'),
      throwsFormatException,
    );
  });

  test('模块分享链接域名白名单只认 https 的临时粘贴站', () {
    expect(isModuleShareLink(Uri.parse('https://shz.al/AbCd12')), isTrue);
    expect(isModuleShareLink(Uri.parse('https://pb.nichi.co/AbCd12')), isTrue);
    expect(isModuleShareLink(Uri.parse('https://bpa.st/raw/AbCd12')), isTrue);
    expect(
      isModuleShareLink(Uri.parse('https://nullpaste.org/raw/AbCd12')),
      isTrue,
    );
    expect(isModuleShareLink(Uri.parse('http://shz.al/AbCd12')), isFalse);
    expect(
      isModuleShareLink(Uri.parse('https://shz.al.evil.example/AbCd12')),
      isFalse,
    );
    expect(isModuleShareLink(Uri.parse('https://example.com/AbCd12')), isFalse);
  });
}
