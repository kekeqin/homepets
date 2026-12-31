/// Matches NonBlankText and DatabaseText in the personal API. Flutter's
/// maxLength counts grapheme clusters, while the API counts Unicode scalars.
enum PersonalInput {
  name('伙伴名字', 24),
  title('目标', 100),
  area('领域', 20),
  note('心情留言', 300);

  const PersonalInput(this._label, this.maxLength);

  final String _label;
  final int maxLength;

  // Dart's trim also removes U+FEFF, which the server preserves. Only scan
  // the edges so a long run of spaces inside pasted text stays inexpensive.
  static final _space = RegExp(r'\p{White_Space}', unicode: true);

  String normalize(String raw) {
    if (this == note) return raw;
    var start = 0;
    var end = raw.length;
    while (start < end && _space.hasMatch(raw[start])) {
      start++;
    }
    while (end > start && _space.hasMatch(raw[end - 1])) {
      end--;
    }
    return raw.substring(start, end);
  }

  String counter(String raw) => '${normalize(raw).runes.length}/$maxLength';

  String? error(String raw) {
    final value = normalize(raw);
    if (this != note && value.isEmpty) return message('string_too_short');
    if (value.contains('\u0000')) return message('string_pattern_mismatch');
    if (value.runes.length > maxLength) return message('string_too_long');
    return null;
  }

  String message(Object? type, {String? label}) {
    final field = label ?? _label;
    return switch (type) {
      'string_too_long' ||
      'value_error.any_str.max_length' => '$field最多 $maxLength 个字符，组合表情会占多个字符。',
      'string_too_short' || 'missing' => '$field不能为空。',
      'string_pattern_mismatch' => '$field含有不支持的字符，请删除后再试。',
      _ => '请检查$field后再试。',
    };
  }
}
