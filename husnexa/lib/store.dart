import 'dart:convert';
import 'dart:io';

/// A line in "My files".
class Past {
  final String name;
  final String? path;
  final String? uri;
  final int size;

  /// More than 1 for folders.
  final int count;
  final String peer;
  final bool sent;
  final DateTime time;

  const Past({
    required this.name,
    this.path,
    this.uri,
    required this.size,
    this.count = 1,
    required this.peer,
    required this.sent,
    required this.time,
  });

  Past.fromJson(Map<String, dynamic> j)
    : name = j['name'] as String,
      path = j['path'] as String?,
      uri = j['uri'] as String?,
      size = j['size'] as int,
      count = j['count'] as int? ?? 1,
      peer = j['peer'] as String,
      sent = j['sent'] as bool,
      time = DateTime.fromMillisecondsSinceEpoch(j['time'] as int);

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': ?path,
    'uri': ?uri,
    'size': size,
    if (count > 1) 'count': count,
    'peer': peer,
    'sent': sent,
    'time': time.millisecondsSinceEpoch,
  };
}

/// Everything the app remembers, in one file.
class Store {
  static const _maxPast = 1000;

  final File _file;
  final Map<String, dynamic> _values;
  final List<Past> past;

  Store._(this._file, this._values, this.past);

  factory Store.open(String folder) {
    final file = File('$folder${Platform.pathSeparator}husnexa.json');
    // After a power cut the main file may be broken; the last good one is next to it.
    for (final candidate in [file, File('${file.path}.old')]) {
      try {
        final json = jsonDecode(candidate.readAsStringSync()) as Map<String, dynamic>;
        final past = [for (final p in json['past'] as List? ?? []) Past.fromJson(p as Map<String, dynamic>)];
        return Store._(file, json['values'] as Map<String, dynamic>, past);
      } on Object {
        continue;
      }
    }
    return Store._(file, {}, []);
  }

  T? get<T>(String key) {
    final value = _values[key];
    return value is T ? value : null;
  }

  void set(String key, Object? value) {
    _values[key] = value;
    save();
  }

  void remember(Iterable<Past> items) {
    past.insertAll(0, items);
    if (past.length > _maxPast) past.removeRange(_maxPast, past.length);
    save();
  }

  void save() {
    _file.parent.createSync(recursive: true);
    final next = File('${_file.path}.new')
      ..writeAsStringSync(jsonEncode({'values': _values, 'past': past}), flush: true);
    if (_file.existsSync()) _file.renameSync('${_file.path}.old');
    next.renameSync(_file.path);
  }
}
