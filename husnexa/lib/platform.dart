import 'dart:io';

import 'package:flutter/services.dart';

/// Something the user picked. On Android it often has no path, only an address that the system opens (`uri`).
class Pick {
  final String? path;
  final String? uri;
  final String name;

  /// Unknown for folders.
  final int? size;
  final bool isFolder;

  const Pick({this.path, this.uri, required this.name, this.size, this.isFolder = false});

  factory Pick.fromMap(Map map) => Pick(
    path: map['path'] as String?,
    uri: map['uri'] as String?,
    name: map['name'] as String,
    size: map['size'] as int?,
    isFolder: map['folder'] == true,
  );

  factory Pick.ofPath(String path) {
    final isFolder = FileSystemEntity.isDirectorySync(path);
    int? size;
    if (!isFolder) {
      try {
        size = File(path).lengthSync();
      } on FileSystemException {
        // Reported when it is sent.
      }
    }
    return Pick(path: path, name: baseName(path), size: size, isFolder: isFolder);
  }

  String get key => path ?? uri!;
}

String baseName(String path) => path.split(RegExp(r'[/\\]')).lastWhere((p) => p.isNotEmpty, orElse: () => path);

/// Names that start something on Windows. They are shown in their folder and never opened by a tap here.
final _program = RegExp(
  r'\.(exe|msi|msp|msix|msixbundle|appx|appxbundle|application|appref-ms|appinstaller|bat|cmd|com|scr|pif|cpl|msc|ps1|'
  r'psm1|vbs|vbe|js|jse|wsf|wsh|hta|jar|py|pyw|lnk|url|reg|inf|gadget|settingcontent-ms|library-ms|search-ms|iso|img|'
  r'vhd|vhdx|chm|diagcab|theme|xll)$',
  caseSensitive: false,
);

bool isProgram(String path) => _program.hasMatch(path);

class InstalledApp {
  final String id;
  final String title;
  final int size;

  const InstalledApp(this.id, this.title, this.size);
}

/// Our own code in the Windows and Android parts of the app.
class NativeSide {
  static const _channel = MethodChannel('husnexa');

  void listen(Future<void> Function(String event, dynamic value) onEvent) {
    _channel.setMethodCallHandler((call) => onEvent(call.method, call.arguments));
  }

  Future<T?> _call<T>(String method, [Object? arguments]) => _channel.invokeMethod<T>(method, arguments);

  Future<List<Pick>> _picks(String method) async => [
    for (final item in await _call<List>(method) ?? const [])
      if (item is String) Pick.ofPath(item) else Pick.fromMap(item as Map),
  ];

  /// Folders and the name of this device: home, downloads, documents (Android), pictures, videos, music, model.
  Future<Map<String, String>> info() async => (await _call<Map>('info'))!.cast<String, String>();

  /// Files the app was started with may be handed over now.
  Future<void> ready() => _call('ready');

  Future<List<Pick>> pickFiles() => _picks('pickFiles');
  Future<List<Pick>> pickPhotos() => _picks('pickPhotos');
  Future<List<Pick>> pickFolder() => _picks('pickFolder');

  /// A folder to save in.
  Future<String?> chooseFolder() => _call('chooseFolder');

  /// Files or a picture from the clipboard.
  Future<List<Pick>> paste() => _picks('paste');

  /// False when the file is gone or nothing can open it.
  Future<bool> open(String target) async =>
      await _call<bool>(Platform.isWindows && isProgram(target) ? 'reveal' : 'open', target) ?? false;

  /// Starts the setup of a new version of this app.
  Future<bool> update(String file) async => await _call<bool>(Platform.isAndroid ? 'open' : 'update', file) ?? false;
  Future<bool> reveal(String path) async => await _call<bool>('reveal', path) ?? false;
  Future<void> share(String text) => _call('share', text);

  // Android

  /// Opens the addresses and returns a number for each. They stay open until [release].
  Future<List<int>> hold(List<String> uris) async => (await _call<List>('hold', uris))!.cast<int>();
  Future<void> release(List<int> numbers) => _call('release', numbers);

  /// Makes sure the app may write to the download folder and show notifications.
  Future<void> askPermissions() => _call('askPermissions');

  /// Makes received files appear in the gallery and other apps.
  Future<void> announce(List<String> paths) => _call('announce', paths);

  /// Keeps the phone awake for a transfer and shows it as a notification. `null` ends that.
  Future<void> working(String? title, [int percent = 0]) => _call('working', {'title': title, 'percent': percent});
  Future<List<InstalledApp>> apps() async => [
    for (final app in (await _call<List>('apps'))!.cast<Map>())
      InstalledApp(app['id'] as String, app['title'] as String, app['size'] as int),
  ];
  Future<Uint8List?> appIcon(String id) => _call('appIcon', id);

  /// Writes the installer of an app into the cache and returns it.
  Future<Pick> packApp(String id) async => Pick.fromMap((await _call<Map>('packApp', id))!);

  // Both, in their own way

  /// Brings the app to the user: the window comes up, or the phone shows a notification.
  Future<void> attention(String title, String text) => _call('attention', {'title': title, 'text': text});

  // Windows

  /// Whether the app goes on when its window is closed: next to the clock on Windows, with a quiet note on Android.
  Future<void> stay(bool on, {required String text, required String open, required String quit}) =>
      _call('stay', {'on': on, 'text': text, 'open': open, 'quit': quit});
  Future<bool> autostart([bool? set]) async => await _call<bool>('autostart', set) ?? false;
  Future<void> quit() => _call('quit');
}
