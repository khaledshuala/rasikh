import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/l10n/tr.dart';
import 'package:rasikh/logic/work_progress.dart';
import 'package:rasikh/ui/progress.dart';

void main() {
  var now = DateTime(2026);
  void pass(int seconds) => now = now.add(Duration(seconds: seconds));
  WorkProgress work({double pace = 5}) => WorkProgress(secondsPerUnit: pace, now: () => now);

  test('the share grows within a step, never reaches its end early and never goes back', () {
    final w = work()..add(20);
    expect(w.value, 0);
    expect(w.left.inSeconds, 100);
    w.begin(10);
    var last = 0.0;
    for (var i = 0; i < 40; i++) {
      pass(5);
      expect(w.value, greaterThanOrEqualTo(last));
      last = w.value;
    }
    expect(last, inInclusiveRange(.4, .5));
    w.end();
    expect(w.value, closeTo(.5, .001));
    w.add(20); // the user asked for more
    expect(w.value, closeTo(.5, .001));
    w.reached(40);
    expect(w.value, 1);
    expect(w.left, Duration.zero);
  });

  test('the remaining time follows the real pace', () {
    final w = work(pace: 5)..add(100);
    for (var i = 0; i < 5; i++) {
      w.begin(10);
      pass(100); // ten seconds a page
      w.end();
    }
    expect(w.pace, closeTo(9.5, .2));
    expect(w.left.inSeconds, closeTo(475, 15));
  });

  test('waiting for the connection and failed steps', () {
    final w = work()..add(10);
    w.begin(5);
    pass(25);
    final before = w.value;
    w.pause(true);
    pass(3600);
    expect(w.value, closeTo(before, .001));
    w
      ..pause(false)
      ..end();
    expect(w.pace, closeTo(5, .1));
    w
      ..begin(5)
      ..drop();
    expect(w.done, 5);
    expect(work().value, 0);
  });

  test('the time is told in words', () {
    Tr.lang = 'en';
    expect(timeLeft(const Duration(seconds: 20)), 'Less than a minute left');
    expect(timeLeft(const Duration(seconds: 130)), 'About 3 min left');
    expect(timeLeft(const Duration(minutes: 125)), 'About 2 h 5 min left');
    expect(percent(.999), '99%');
    Tr.lang = 'ar';
  });
}
