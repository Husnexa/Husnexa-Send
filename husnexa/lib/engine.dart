import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// An answer of the engine that means "no", such as `bad_code`.
class EngineError implements Exception {
  final String code;

  const EngineError(this.code);

  @override
  String toString() => code;
}

/// Talks to the engine (`engine/src/ffi.rs`). Tests use another one.
abstract class Engine {
  /// Devices and transfers as they change.
  void listen(void Function(Map<String, dynamic> event) onEvent);

  dynamic run(String command, [Map<String, Object?> arguments = const {}]);

  /// For commands that read many files or wait for the network.
  Future<dynamic> runLong(String command, [Map<String, Object?> arguments = const {}]);
}

class NativeEngine implements Engine {
  static final _library = DynamicLibrary.open(
    Platform.isWindows
        ? '${File(Platform.resolvedExecutable).parent.path}\\husnexa_engine.dll'
        : 'libhusnexa_engine.so',
  );
  static final _do = _library
      .lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>), Pointer<Utf8> Function(Pointer<Utf8>)>('hx_do');
  static final _free = _library.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('hx_free');
  static final _listen = _library
      .lookupFunction<
        Void Function(Pointer<NativeFunction<Void Function(Pointer<Utf8>)>>),
        void Function(Pointer<NativeFunction<Void Function(Pointer<Utf8>)>>)
      >('hx_listen');

  // The engine calls it from its own threads for as long as the app lives.
  NativeCallable<Void Function(Pointer<Utf8>)>? _callback;

  @override
  void listen(void Function(Map<String, dynamic>) onEvent) {
    _callback = NativeCallable<Void Function(Pointer<Utf8>)>.listener((Pointer<Utf8> text) {
      final event = jsonDecode(text.toDartString()) as Map<String, dynamic>;
      _free(text);
      onEvent(event);
    });
    _listen(_callback!.nativeFunction);
  }

  static dynamic _run(String command) {
    final text = command.toNativeUtf8();
    final pointer = _do(text);
    malloc.free(text);
    final answer = jsonDecode(pointer.toDartString()) as Map<String, dynamic>;
    _free(pointer);
    if (answer['error'] case final String error) throw EngineError(error);
    return answer['ok'];
  }

  @override
  dynamic run(String command, [Map<String, Object?> arguments = const {}]) =>
      _run(jsonEncode({'do': command, ...arguments}));

  @override
  Future<dynamic> runLong(String command, [Map<String, Object?> arguments = const {}]) {
    final text = jsonEncode({'do': command, ...arguments});
    return Isolate.run(() => _run(text));
  }
}
