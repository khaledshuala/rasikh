import 'dart:math';

/// How far a long piece of work is, and about how long the rest will take.
/// Work is counted in units, here pages. The answer of an AI service comes at once after a long silence, so within a step
/// the share grows with the time such a step usually takes.
class WorkProgress {
  WorkProgress({required this.secondsPerUnit, DateTime Function() now = DateTime.now})
      : _now = now {
    _since = now();
  }

  /// What earlier work showed; the longer this work runs, the more its own pace counts.
  final double secondsPerUnit;
  final DateTime Function() _now;

  /// The earlier pace weighs as much as this many units.
  static const _trust = 6;

  var _total = 0.0, _done = 0.0, _step = 0.0, _shown = 0.0;
  late DateTime _since;
  DateTime? _stepSince, _pausedAt;
  var _paused = Duration.zero, _stepPaused = Duration.zero;

  void add(double units) => _total += units;

  /// A step that finishes [units] when it ends.
  void begin(double units) {
    _step = units;
    _stepSince = _now();
    _stepPaused = _paused;
  }

  void end() {
    _done = min(_total, _done + _step);
    _step = 0;
  }

  /// The step failed and is done again.
  void drop() => _step = 0;

  /// Everything up to [units] is finished, whatever the steps added up to.
  void reached(double units) {
    _done = min(_total, max(_done, units));
    _step = 0;
  }

  double get done => _done;

  /// Waiting for a connection says nothing about the pace.
  void pause(bool on) {
    if (on) {
      _pausedAt ??= _now();
    } else if (_pausedAt case final at?) {
      _paused += _now().difference(at);
      _pausedAt = null;
    }
  }

  double _seconds(DateTime since, Duration pausedBefore) =>
      ((_pausedAt ?? _now()).difference(since) - (_paused - pausedBefore)).inMilliseconds / 1000;

  /// Seconds for one unit as seen so far.
  double get pace {
    // The running step is not counted: nobody knows how much of it is done.
    final spent = _seconds(_since, Duration.zero) - (_step > 0 ? _seconds(_stepSince!, _stepPaused) : 0);
    return (max(0, spent) + secondsPerUnit * _trust) / (_done + _trust);
  }

  double get _within {
    if (_step == 0) return 0;
    final usual = max(1, _step * pace);
    return _step * .97 * (1 - exp(-1.6 * _seconds(_stepSince!, _stepPaused) / usual));
  }

  /// From 0 to 1; never goes back, and 1 only when all is done.
  double get value {
    if (_total <= 0) return 0;
    final v = (_done + _within) / _total;
    return _shown = max(_shown, _done >= _total ? 1.0 : min(v, .99));
  }

  Duration get left => Duration(seconds: max(0, (_total * (1 - value) * pace).round()));
}
