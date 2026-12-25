import 'package:flutter/widgets.dart';

import 'words/ar.dart';
import 'words/bn.dart';
import 'words/de.dart';
import 'words/en.dart';
import 'words/es.dart';
import 'words/fa.dart';
import 'words/fr.dart';
import 'words/hi.dart';
import 'words/id.dart';
import 'words/it.dart';
import 'words/ja.dart';
import 'words/ko.dart';
import 'words/pl.dart';
import 'words/pt.dart';
import 'words/ur_latin.dart';
import 'words/ru.dart';
import 'words/tr.dart';
import 'words/ur.dart';
import 'words/vi.dart';
import 'words/zh.dart';

/// The languages of the app. For a new one, copy words/en.dart, translate it and add a line here.
enum Lang {
  english('English', Locale('en'), en),
  arabic('العربية', Locale('ar'), ar),
  bengali('বাংলা', Locale('bn'), bn),
  chinese('简体中文', Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'), zh),
  french('Français', Locale('fr'), fr),
  german('Deutsch', Locale('de'), de),
  hindi('हिन्दी', Locale('hi'), hi),
  indonesian('Bahasa Indonesia', Locale('id'), id),
  italian('Italiano', Locale('it'), it),
  japanese('日本語', Locale('ja'), ja),
  korean('한국어', Locale('ko'), ko),
  persian('فارسی', Locale('fa'), fa),
  polish('Polski', Locale('pl'), pl),
  portuguese('Português', Locale('pt'), pt),
  roman('Roman Urdu', Locale('en', 'PK'), urLatin),
  russian('Русский', Locale('ru'), ru),
  spanish('Español', Locale('es'), es),
  turkish('Türkçe', Locale('tr'), tr),
  urdu('اردو', Locale('ur'), ur),
  vietnamese('Tiếng Việt', Locale('vi'), vi);

  /// In the language itself, so that everybody finds their own.
  final String title;
  final Locale locale;
  final Map<String, String> words;

  const Lang(this.title, this.locale, this.words);

  bool get isRightToLeft => const {'ar', 'fa', 'ur'}.contains(locale.languageCode);

  static Lang ofSystem(Locale system) =>
      values.where((l) => l.locale.languageCode == system.languageCode).firstOrNull ?? english;
}

Lang currentLang = Lang.english;

/// A text in the current language. `{}` is replaced by the arguments, one after the other.
String say(String key, [List<Object> values = const []]) {
  var text = currentLang.words[key] ?? en[key] ?? key;
  for (final value in values) {
    text = text.replaceFirst('{}', '$value');
  }
  return text;
}

/// The beginning of a text that may be very long.
String startOf(String text, int length) {
  final start = text.characters.take(length + 1);
  return start.length > length ? '${start.take(length)}…' : text;
}

/// A file name that always shows its ending, because that says what the file is.
String shortName(String name) {
  final letters = name.characters;
  return letters.length <= 46 ? name : '${letters.take(28)}…${letters.takeLast(16)}';
}

/// The text for an error of the engine, such as `cannot_read: photo.jpg`.
String sayError(String error) {
  final parts = error.split(': ');
  final key = 'error_${parts[0]}';
  if (!en.containsKey(key)) return say('error_other', [error]);
  final rest = parts.length > 1 ? parts[1] : '';
  return say(key, [rest]);
}

/// Keeps a name or a time in one piece between words that run the other way.
String apart(String text) => currentLang.isRightToLeft ? '\u2068$text\u2069' : text;

String saySize(num bytes) {
  final size = _size(bytes);
  // Between Arabic letters "2 MB" would turn into "MB 2".
  return currentLang.isRightToLeft ? '\u2066$size\u2069' : size;
}

String _size(num bytes) {
  final [byte, ...units] = switch (currentLang) {
    Lang.french => ['o', 'Ko', 'Mo', 'Go'],
    Lang.russian => ['Б', 'КБ', 'МБ', 'ГБ'],
    _ => ['B', 'KB', 'MB', 'GB'],
  };
  if (bytes < 1000) return '${bytes.toInt()} $byte';
  var value = bytes / 1000;
  for (final unit in units) {
    if (value < 1000 || unit == units.last) return '${_number(value, value < 10 ? 1 : 0)} $unit';
    value /= 1000;
  }
  return '';
}

/// 1.5 or 1,5.
String _number(double value, int digits) {
  final text = value.toStringAsFixed(digits);
  const comma = {'de', 'es', 'fr', 'id', 'it', 'pl', 'pt', 'ru', 'tr', 'vi'};
  return comma.contains(currentLang.locale.languageCode) ? text.replaceFirst('.', ',') : text;
}

String sayTime(int seconds) {
  if (seconds < 60) return say('seconds', [seconds]);
  if (seconds < 3600) return say('minutes', [(seconds / 60).round()]);
  return say('hours', [_number(seconds / 3600, 1)]);
}

String sayCount(int count) => count == 1 ? say('one_file') : say('count_files', [count]);
