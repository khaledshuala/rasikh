import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// The fast cores among those with the top speeds [kHz]: all but the slowest kind.
/// Empty when the cores are alike or even the slowest kind is quick, because then there is nothing to choose.
List<int> fastCores(List<int> kHz) {
  if (kHz.isEmpty) return const [];
  final slowest = kHz.reduce((a, b) => a < b ? a : b);
  if (slowest >= 2700000) return const [];
  return [for (final (i, k) in kHz.indexed) if (k > slowest) i];
}

/// Keeps heavy work off the small cores of a phone, where it takes several times as long.
/// Threads started inside [run] inherit the choice.
class FastCores {
  FastCores._(this.cores, this._get, this._set, this._nice);

  /// Numbers of the fast cores; empty when the system chooses.
  final List<int> cores;
  final int Function(int, int, Pointer<Uint8>)? _get, _set;
  final int Function(int, int, int)? _nice;

  static const _bytes = 128;

  /// Threads for one job.
  int get threads => cores.isEmpty ? (Platform.numberOfProcessors ~/ 2).clamp(2, 4) : cores.length.clamp(2, 4);

  factory FastCores.find() {
    try {
      final kHz = [
        for (var i = 0; i < Platform.numberOfProcessors; i++)
          int.parse(File('/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq').readAsStringSync().trim())
      ];
      final lib = DynamicLibrary.process();
      int Function(int, int, Pointer<Uint8>) mask(String name) => lib.lookupFunction<Int Function(Int, Size, Pointer<Uint8>),
          int Function(int, int, Pointer<Uint8>)>(name);
      return FastCores._(fastCores(kHz), mask('sched_getaffinity'), mask('sched_setaffinity'),
          lib.lookupFunction<Int Function(Int, Uint32, Int), int Function(int, int, int)>('setpriority'));
    } catch (_) {
      return FastCores._(const [], null, null, null); // Not readable on this phone: the system chooses.
    }
  }

  /// Runs [work] on the fast cores, a little ahead of background work. Without permission it runs as usual.
  T run<T>(T Function() work) {
    final get = _get, set = _set;
    if (cores.isEmpty || get == null || set == null) return work();
    return using((a) {
      final before = a<Uint8>(_bytes), wanted = a<Uint8>(_bytes);
      if (get(0, _bytes, before) < 0) return work();
      for (final c in cores) {
        wanted[c >> 3] |= 1 << (c & 7);
      }
      set(0, _bytes, wanted);
      _nice?.call(0, 0, -4);
      try {
        return work();
      } finally {
        // The thread goes back to a pool and must not keep the choice.
        set(0, _bytes, before);
        _nice?.call(0, 0, 0);
      }
    });
  }
}
