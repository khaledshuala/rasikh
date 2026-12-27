/// Runs a small ONNX model with the runtime that the reading voice brings along.
///
/// Only the calls this app needs; their places in the table never change between versions of the runtime.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../core/result.dart';

typedef _P = Pointer<Void>;

final class _ApiBase extends Struct {
  external Pointer<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>> getApi;
  external Pointer<Void> versionString;
}

const _apiVersion = 16;

/// A model with one int64 input and one int64 output of the same shape [1, n].
class SequenceModel {
  SequenceModel(String path, {required this.input, required this.output}) {
    final lib = DynamicLibrary.open('libonnxruntime.so');
    final base = lib.lookupFunction<Pointer<_ApiBase> Function(), Pointer<_ApiBase> Function()>('OrtGetApiBase')();
    _api = base.ref.getApi.asFunction<Pointer<Pointer<Void>> Function(int)>()(_apiVersion);
    if (_api == nullptr) fail(ErrorCode.speech, _broken, {'why': 'runtime version'});
    using((a) {
      final out = a<_P>();
      _check(_at<NativeFunction<_P Function(Int32, Pointer<Utf8>, Pointer<_P>)>>(3)
          .asFunction<_P Function(int, Pointer<Utf8>, Pointer<_P>)>()(3, 'rasikh'.toNativeUtf8(allocator: a), out));
      _env = out.value;
      _check(_at<NativeFunction<_P Function(Pointer<_P>)>>(10).asFunction<_P Function(Pointer<_P>)>()(out));
      final options = out.value;
      _check(_at<NativeFunction<_P Function(_P, Int32)>>(24).asFunction<_P Function(_P, int)>()(options, 1));
      // See NaturalVoice: the kernels for SME phones are not used.
      _check(_at<NativeFunction<_P Function(_P, Pointer<Utf8>, Pointer<Utf8>)>>(130)
          .asFunction<_P Function(_P, Pointer<Utf8>, Pointer<Utf8>)>()(
          options, 'mlas.disable_kleidiai'.toNativeUtf8(allocator: a), '1'.toNativeUtf8(allocator: a)));
      final status = _at<NativeFunction<_P Function(_P, Pointer<Utf8>, _P, Pointer<_P>)>>(7)
          .asFunction<_P Function(_P, Pointer<Utf8>, _P, Pointer<_P>)>()(_env, path.toNativeUtf8(allocator: a), options, out);
      _release(100, options);
      _check(status);
      _session = out.value;
      _check(_at<NativeFunction<_P Function(Int32, Int32, Pointer<_P>)>>(69).asFunction<_P Function(int, int, Pointer<_P>)>()(1, 0, out));
      _memory = out.value;
    });
  }

  static const _broken = 'تعذّر تشغيل القارئ الطبيعي.';
  final String input, output;
  late final Pointer<Pointer<Void>> _api;
  late final _P _env, _session, _memory;

  Pointer<T> _at<T extends NativeType>(int i) => (_api + i).value.cast<T>();

  void _release(int i, _P p) => _at<NativeFunction<Void Function(_P)>>(i).asFunction<void Function(_P)>()(p);

  void _check(_P status) {
    if (status == nullptr) return;
    final why = _at<NativeFunction<Pointer<Utf8> Function(_P)>>(2).asFunction<Pointer<Utf8> Function(_P)>()(status).toDartString();
    _release(93, status);
    fail(ErrorCode.speech, _broken, {'why': why});
  }

  List<int> run(List<int> ids) => using((a) {
        final data = a<Int64>(ids.length);
        data.asTypedList(ids.length).setAll(0, ids);
        final shape = a<Int64>(2);
        shape[0] = 1;
        shape[1] = ids.length;
        final tensor = a<_P>(), result = a<_P>(), values = a<Pointer<Int64>>();
        final names = a<Pointer<Utf8>>(2);
        names[0] = input.toNativeUtf8(allocator: a);
        names[1] = output.toNativeUtf8(allocator: a);
        result.value = nullptr;
        // 7 is the runtime's code for 64-bit integers.
        _check(_at<NativeFunction<_P Function(_P, Pointer<Int64>, Size, Pointer<Int64>, Size, Int32, Pointer<_P>)>>(49)
            .asFunction<_P Function(_P, Pointer<Int64>, int, Pointer<Int64>, int, int, Pointer<_P>)>()(
                _memory, data, ids.length * 8, shape, 2, 7, tensor));
        final status = _at<
                    NativeFunction<
                        _P Function(_P, _P, Pointer<Pointer<Utf8>>, Pointer<_P>, Size, Pointer<Pointer<Utf8>>, Size, Pointer<_P>)>>(9)
                .asFunction<_P Function(_P, _P, Pointer<Pointer<Utf8>>, Pointer<_P>, int, Pointer<Pointer<Utf8>>, int, Pointer<_P>)>()(
            _session, nullptr, names, tensor, 1, names + 1, 1, result);
        _release(96, tensor.value);
        _check(status);
        try {
          _check(_at<NativeFunction<_P Function(_P, Pointer<Pointer<Int64>>)>>(51)
              .asFunction<_P Function(_P, Pointer<Pointer<Int64>>)>()(result.value, values));
          return List.of(values.value.asTypedList(ids.length));
        } finally {
          _release(96, result.value);
        }
      });

  void close() {
    _release(95, _session);
    _release(94, _memory);
    _release(92, _env);
  }
}
