// lib/services/notification_service.dart
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../data/database.dart';
import '../models/schedule_settings.dart';

/// Manages the 7-day rolling lock-screen study notifications.
class NotificationService {
  NotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  static const String channelId = 'syllabus_daily_focus';
  static const String channelName = 'Daily Study Focus';
  static const String channelDescription =
      "Morning lock-screen list of today's scheduled topics.";

  static const int _baseNotificationId = 100;
  static const int _rollingDays = 7;
  static const int _testNotificationId = 999;
  static const String catchUpBody =
      'Catch-Up Day: Review tricky notes or rest up.';

  bool _initialized = false;

  /// Initializes timezones, the plugin, and the high-importance Android channel.
  Future<void> init() async {
    if (_initialized) return;

    tz.initializeTimeZones();
    final localName = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localName));

    const initSettings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(initSettings);

    final android = _androidImpl;
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDescription,
        importance: Importance.high,
      ),
    );

    _initialized = true;
  }

  /// Requests the Android 13+ POST_NOTIFICATIONS permission. Returns false
  /// instead of throwing when the user declines or the platform lacks support.
  Future<bool> requestPermission() async {
    final granted = await _androidImpl?.requestNotificationsPermission();
    return granted ?? false;
  }

  /// Fires an immediate test notification.
  Future<void> sendTestNotification() async {
    if (!_initialized) await init();
    await _plugin.show(
      _testNotificationId,
      'SyllabusPulse test',
      'Notifications are working. Your daily focus will arrive at the set time.',
      _details('Notifications are working.'),
    );
  }

  /// Cancels every scheduled notification.
  Future<void> cancelAllScheduled() async {
    if (!_initialized) await init();
    await _plugin.cancelAll();
  }

  /// Cancels all scheduled notifications, then schedules one per day for the
  /// next 7 days. Each notification names the topics assigned to that day.
  ///
  /// [now] is injectable for testing. Call after launch, import, settings
  /// changes, and every triage action.
  Future<void> rescheduleNext7Days({
    required AppDatabase db,
    required ScheduleSettings settings,
    DateTime? now,
  }) async {
    if (!_initialized) await init();

    final current = now ?? DateTime.now();
    final today = normalizeDate(current);
    final nowTz = tz.TZDateTime.from(current, tz.local);

    await _plugin.cancelAll();

    for (var i = 0; i < _rollingDays; i++) {
      final targetDate = today.add(Duration(days: i));

      final fireAt = tz.TZDateTime(
        tz.local,
        targetDate.year,
        targetDate.month,
        targetDate.day,
        settings.notificationHour,
        settings.notificationMinute,
      );

      // If today's notification time has already passed, start from tomorrow.
      if (!fireAt.isAfter(nowTz)) continue;

      final topics = await db.getTopicsForDate(targetDate);
      final isCatchUpDay = targetDate.weekday == settings.catchUpWeekday;

      final String? body = topics.isNotEmpty
          ? _buildBody(topics)
          : (isCatchUpDay ? catchUpBody : null);

      // No topics and not a catch-up day: nothing to announce.
      if (body == null) continue;

      await _plugin.zonedSchedule(
        _baseNotificationId + i,
        i == 0 ? "Today's Focus" : 'Upcoming Focus',
        body,
        fireAt,
        _details(body),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  AndroidFlutterLocalNotificationsPlugin? get _androidImpl =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  /// Builds e.g. "Study: Heart Failure Drugs • Review: Renal Tubular Acidosis".
  String _buildBody(List<Topic> topics) {
    final studies = topics
        .where((t) => t.revisionStage == stageFresh)
        .map((t) => t.topicTitle)
        .toList();
    final reviews = topics
        .where((t) => t.revisionStage > stageFresh)
        .map((t) => t.topicTitle)
        .toList();

    final parts = <String>[];
    if (studies.isNotEmpty) parts.add('Study: ${studies.join(', ')}');
    if (reviews.isNotEmpty) parts.add('Review: ${reviews.join(', ')}');
    return parts.join(' • ');
  }

  NotificationDetails _details(String body) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.high,
        priority: Priority.high,
        visibility: NotificationVisibility.public,
        category: AndroidNotificationCategory.reminder,
        styleInformation: BigTextStyleInformation(body),
      ),
    );
  }
}
