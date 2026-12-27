import 'package:lpinyin/lpinyin.dart';

String normalizedSearchText(String text) {
  final value = String.fromCharCodes(
    text.runes.map(
      (rune) => rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune,
    ),
  );
  return value
      .toLowerCase()
      .replaceAllMapped(RegExp(r'第\s*(\d+)\s*([季部期])'), (match) {
        final digits = int.tryParse(match.group(1) ?? '');
        if (digits == null || digits <= 0 || digits >= 100) {
          return match.group(0)!;
        }
        return '第${_chineseNumber(digits)}${match.group(2)}';
      })
      .replaceAll(
        RegExp(r'[\s\u3000，。！？、：；·「」『』（）【】《》“”‘’.,!?:;\-_/()\[\]{}]+'),
        '',
      );
}

String _chineseNumber(int value) {
  const digits = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
  if (value < 10) return digits[value];
  final tens = value ~/ 10;
  final ones = value % 10;
  return '${tens == 1 ? '' : digits[tens]}十${ones == 0 ? '' : digits[ones]}';
}

bool matchesTitle(String title, String query) {
  final term = normalizedSearchText(query);
  if (term.isEmpty) return true;
  final text = normalizedSearchText(title);
  if (text.contains(term)) return true;
  try {
    return PinyinHelper.getShortPinyin(text).toLowerCase().contains(term);
  } on PinyinException {
    return false;
  }
}
