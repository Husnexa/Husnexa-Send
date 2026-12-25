import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'engine.dart';

const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.2');
const _newest = String.fromEnvironment(
  'UPDATE_URL',
  defaultValue: 'https://api.github.com/repos/Husnexa/Husnexa-Send/releases/latest',
);

class AppUpdate {
  final String version;
  final Uri url;
  final int size;

  /// The checksum that GitHub calculated for the file.
  final String sha256;

  /// The signature of the maker, a small file next to it.
  final Uri signature;

  const AppUpdate(this.version, this.url, this.size, this.sha256, this.signature);

  /// Null when the release is not newer or has no file for this kind of device.
  static AppUpdate? read(Map<String, dynamic> release, {String current = appVersion, String? ending}) {
    final version = (release['tag_name'] as String).replaceFirst(RegExp('^v'), '');
    final wanted = ending ?? fileEnding;
    if (wanted == null || !isNewer(version, current)) return null;
    final assets = (release['assets'] as List).cast<Map<String, dynamic>>();
    for (final asset in assets) {
      final digest = asset['digest'] as String? ?? '';
      final signature = assets.where((a) => a['name'] == '${asset['name']}.sig').firstOrNull;
      if (signature != null && (asset['name'] as String).endsWith(wanted) && digest.startsWith('sha256:')) {
        return AppUpdate(
          version,
          Uri.parse(asset['browser_download_url'] as String),
          asset['size'] as int,
          digest.substring(7),
          Uri.parse(signature['browser_download_url'] as String),
        );
      }
    }
    return null;
  }
}

/// How the release file for this device ends.
String? get fileEnding => switch (Abi.current()) {
  Abi.windowsX64 => '-Setup.exe',
  Abi.androidArm64 => '-arm64-v8a.apk',
  Abi.androidArm => '-armeabi-v7a.apk',
  Abi.androidX64 => '-x86_64.apk',
  _ => null,
};

bool isNewer(String a, String b) {
  List<int> numbers(String v) => [for (final part in '$v.0.0'.split('.').take(3)) int.tryParse(part) ?? 0];
  final (x, y) = (numbers(a), numbers(b));
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] > y[i];
  }
  return false;
}

HttpClient _client() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 15)
  ..userAgent = 'Husnexa-Send';

Future<AppUpdate?> findUpdate() async {
  final client = _client();
  try {
    final response = await (await client.getUrl(Uri.parse(_newest))).close();
    // Nothing was released yet.
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) throw HttpException('${response.statusCode}');
    return AppUpdate.read(jsonDecode(await utf8.decodeStream(response)) as Map<String, dynamic>);
  } finally {
    client.close(force: true);
  }
}

/// Downloads the update and checks that it is exactly the released file and that its maker has signed it.
Future<String> downloadUpdate(AppUpdate update, Engine engine, void Function(double) onProgress) async {
  final folder = await Directory.systemTemp.createTemp('husnexa-update-');
  final file = File('${folder.path}${Platform.pathSeparator}HusnexaSend${fileEnding!}');
  final client = _client();
  final String signature;
  try {
    final small = await (await client.getUrl(update.signature)).close();
    if (small.statusCode != HttpStatus.ok || small.contentLength > 1000) throw HttpException('${small.statusCode}');
    signature = await utf8.decodeStream(small);
    final response = await (await client.getUrl(update.url)).close();
    if (response.statusCode != HttpStatus.ok) throw HttpException('${response.statusCode}');
    final sink = file.openWrite();
    var got = 0;
    try {
      await sink.addStream(
        response.timeout(const Duration(seconds: 30)).map((chunk) {
          got += chunk.length;
          onProgress((got / update.size).clamp(0, 1));
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
  } finally {
    client.close(force: true);
  }
  final whole = (await sha256.bind(file.openRead()).first).toString() == update.sha256;
  if (!whole || await engine.runLong('signed', {'file': file.path, 'signature': signature}) != true) {
    await folder.delete(recursive: true);
    throw const FormatException('damaged');
  }
  return file.path;
}
