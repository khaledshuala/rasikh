import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../l10n/tr.dart';
import 'settings.dart';

/// One daily reminder at the chosen minute. An inexact alarm can arrive hours late,
/// so it is only the fallback when the phone refuses exact ones.
class Reminders {
  final _n = FlutterLocalNotificationsPlugin();
  var _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
    } catch (_) {
      // Unknown zone name: UTC keeps the reminder working, only shifted.
    }
    await _n.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('ic_notification')));
    _ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _n.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  Future<bool> askPermission() async {
    await _init();
    return await _android?.requestNotificationsPermission() ?? false;
  }

  Future<void> apply(Settings s) async {
    await _init();
    await _n.cancelAll();
    if (!s.reminder) return;
    final now = tz.TZDateTime.now(tz.local);
    final t = s.reminderTime;
    var at = tz.TZDateTime(tz.local, now.year, now.month, now.day, t.hour, t.minute);
    if (!at.isAfter(now)) at = tz.TZDateTime(tz.local, now.year, now.month, now.day + 1, t.hour, t.minute);
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    await _n.zonedSchedule(
      id: 1,
      title: tr('حان وقت المذاكرة'),
      body: tr('بضع دقائق اليوم تحفظ ما تعلمته.'),
      scheduledDate: at,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails('daily', tr('تذكير يومي')),
      ),
      androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }
}
