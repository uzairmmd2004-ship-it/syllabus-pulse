// lib/providers/study_provider.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/database.dart';
import '../models/schedule_settings.dart';
import '../services/notification_service.dart';
import '../services/scheduler_service.dart';

/// Captured state of one topic row, used to restore it on undo.
@immutable
class TopicRowState {
  final int id;
  final int status;
  final int revisionStage;
  final DateTime? assignedDate;
  final DateTime? completedAt;

  const TopicRowState({
    required this.id,
    required this.status,
    required this.revisionStage,
    required this.assignedDate,
    required this.completedAt,
  });
}

/// Snapshot of every topic row taken before a triage action. Restoring all rows,
/// not just the triaged one, undoes the dates that the recalculation moved.
@immutable
class TriageSnapshot {
  final List<TopicRowState> rows;

  const TriageSnapshot(this.rows);
}

/// Coordinates the database, scheduler, notifications, and settings.
/// Every mutation runs through a single serial queue, so rapid taps cannot
/// interleave reads and writes.
class StudyProvider extends ChangeNotifier {
  StudyProvider({
    required this.db,
    required SharedPreferencesAsync prefs,
    required this.notifications,
    this.scheduler = const SchedulerService(),
    DateTime Function()? clock,
  })  : _prefs = prefs,
        _clock = clock ?? DateTime.now {
    _settings = ScheduleSettings.defaults(now: _clock());
    _today = normalizeDate(_clock());
  }

  final AppDatabase db;
  final NotificationService notifications;
  final SchedulerService scheduler;

  final SharedPreferencesAsync _prefs;
  final DateTime Function() _clock;

  static const String _kExamDate = 'exam_date';
  static const String _kNotifHour = 'notif_hour';
  static const String _kNotifMinute = 'notif_minute';
  static const String _kNewCap = 'new_cap';
  static const String _kReviewCap = 'review_cap';
  static const String _kCatchUp = 'catch_up_weekday';
  static const String _kBuffer = 'revision_buffer';
  static const String _kPanic = 'panic_mode';

  late ScheduleSettings _settings;
  late DateTime _today;
  bool _overloaded = false;
  bool _initialized = false;
  TriageSnapshot? _undoSnapshot;
  Future<void> _queue = Future<void>.value();
  Stream<List<Topic>>? _queueStream;
  Stream<List<Topic>>? _allTopicsStream;

  // ---------------------------------------------------------------------------
  // Read-only state for the UI
  // ---------------------------------------------------------------------------

  ScheduleSettings get settings => _settings;
  DateTime get today => _today;
  bool get isInitialized => _initialized;
  bool get isScheduleOverloaded => _overloaded;
  bool get canUndo => _undoSnapshot != null;

  /// Whole days from today until the exam. Zero or negative once the exam has passed.
  int get daysUntilExam =>
      normalizeDate(_settings.examDate).difference(_today).inDays;

  /// Reactive list of today's queue. The stream is recreated after a day change,
  /// so a StreamBuilder rebinds to the new date.
  Stream<List<Topic>> get todayQueue =>
      _queueStream ??= db.watchTodayQueue(today: _today);

  /// Reactive list of all topics in syllabus order, for progress and the Syllabus tree.
  Stream<List<Topic>> get allTopicsStream =>
      _allTopicsStream ??= db.watchAllTopicsSorted();

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// Loads settings, initializes notifications, and rebalances the schedule.
  /// Also runs on app launch.
  Future<void> init() => _enqueue(() async {
        _settings = await _loadSettings();
        _today = normalizeDate(_clock());
        await notifications.init();
        await notifications.requestPermission();
        await _rebalance();
        _initialized = true;
        notifyListeners();
      });

  /// Called when the app returns to the foreground. Refreshes the date. If the
  /// calendar day changed, the schedule is recalculated. Notifications are
  /// refreshed every time.
  Future<void> refreshOnResume() => _enqueue(() async {
        final now = normalizeDate(_clock());
        final dayChanged = now != _today;
        _today = now;

        if (dayChanged) {
          _undoSnapshot = null;
          _queueStream = null;
          await _rebalance();
        } else {
          await _refreshNotifications();
        }
        notifyListeners();
      });

  // ---------------------------------------------------------------------------
  // End-of-day triage
  // ---------------------------------------------------------------------------

  /// Done: advances the spaced-repetition stage, or masters the topic at stage 3.
  Future<void> markTopicDone(int topicId) => _applyTriage(
        topicId: topicId,
        startDate: null,
        outcomeFor: (topic) => scheduler.completeTopic(
          topic: topic,
          settings: _settings,
          today: _today,
          now: _clock(),
        ),
      );

  /// Partial: marks the topic partial and recalculates from tomorrow.
  Future<void> markTopicPartial(int topicId) => _applyTriage(
        topicId: topicId,
        startDate: _today.add(const Duration(days: 1)),
        outcomeFor: (topic) => scheduler.partialOutcome(
          topic: topic,
          today: _today,
        ),
      );

  /// Carry Over: clears the date and recalculates from tomorrow.
  Future<void> carryOverTopic(int topicId) => _applyTriage(
        topicId: topicId,
        startDate: _today.add(const Duration(days: 1)),
        outcomeFor: (topic) => scheduler.carryOverOutcome(topic: topic),
      );

  /// Restores the whole-schedule snapshot taken before the last triage action,
  /// then recalculates and refreshes notifications. Returns false when nothing
  /// can be undone.
  Future<bool> undoLastTriage() => _enqueue(() async {
        final snapshot = _undoSnapshot;
        if (snapshot == null) return false;

        await db.transaction(() async {
          for (final row in snapshot.rows) {
            await db.updateTriage(
              id: row.id,
              status: row.status,
              revisionStage: row.revisionStage,
              assignedDate: row.assignedDate,
              completedAt: row.completedAt,
            );
          }
        });

        _undoSnapshot = null;
        await _rebalance();
        notifyListeners();
        return true;
      });

  /// Pulls the next pending, unassigned topic onto today. Returns false when
  /// there is nothing left to pull.
  ///
  /// Known limitation: a pulled topic is an ordinary new topic. The next
  /// triage action re-runs the full distribution, so it can move. Pinning
  /// topics would need a change to the scheduler.
  Future<bool> studyNextTopicEarly() => _enqueue(() async {
        final next = await db.getNextPendingTopic();
        if (next == null) return false;

        await db.updateScheduleDates({next.id: _today});
        _undoSnapshot = null;
        await _refreshNotifications();
        notifyListeners();
        return true;
      });

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  /// Persists new settings, rebalances the schedule, and refreshes notifications.
  /// Clears undo, since a restored snapshot could conflict with the new settings.
  Future<void> updateSettings(ScheduleSettings next) => _enqueue(() async {
        _settings = _sanitize(next);
        _undoSnapshot = null;
        await _saveSettings(_settings);
        await _rebalance();
        notifyListeners();
      });

  /// Fires an immediate test notification.
  Future<void> sendTestNotification() => notifications.sendTestNotification();

  /// Requests the Android 13+ notification permission. Returns false if denied.
  Future<bool> requestNotificationPermission() =>
      notifications.requestPermission();

  // ---------------------------------------------------------------------------
  // Hooks for syllabus import, export, and reset (used by SyllabusIoService)
  // ---------------------------------------------------------------------------

  /// Batch-inserts imported drafts, rebalances, and refreshes notifications.
  /// Returns the number of rows inserted.
  Future<int> importTopicDrafts(List<TopicDraft> drafts) => _enqueue(() async {
        final count = await db.insertTopicDrafts(drafts);
        _undoSnapshot = null;
        await _rebalance();
        notifyListeners();
        return count;
      });

  /// Returns every topic in syllabus order. Read-only, so it skips the queue.
  Future<List<Topic>> exportAllTopics() => db.getAllTopicsSorted();

  /// Adds one topic from the add/edit dialog. Returns the new row id.
  Future<int> addTopic(TopicsCompanion entry) => _enqueue(() async {
        final id = await db.insertTopic(entry);
        _undoSnapshot = null;
        await _rebalance();
        notifyListeners();
        return id;
      });

  /// Updates editable fields of one topic. Returns false if the row was missing.
  Future<bool> updateTopic(TopicsCompanion entry) => _enqueue(() async {
        final ok = await db.updateTopicDetails(entry);
        _undoSnapshot = null;
        await _rebalance();
        notifyListeners();
        return ok;
      });

  /// Deletes one topic and rebalances.
  Future<void> deleteTopic(int topicId) => _enqueue(() async {
        await db.deleteTopic(topicId);
        _undoSnapshot = null;
        await _rebalance();
        notifyListeners();
      });

  /// Deletes every topic and cancels all scheduled notifications.
  /// Pass [resetSettings] to also restore default settings.
  Future<void> clearAllData({bool resetSettings = false}) => _enqueue(() async {
        await db.clearAllTopics();
        _undoSnapshot = null;
        _overloaded = false;
        if (resetSettings) {
          _settings = ScheduleSettings.defaults(now: _clock());
          await _saveSettings(_settings);
        }
        await notifications.cancelAllScheduled();
        notifyListeners();
      });

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  Future<void> _applyTriage({
    required int topicId,
    required DateTime? startDate,
    required TriageOutcome Function(Topic topic) outcomeFor,
  }) {
    return _enqueue(() async {
      final topic = await db.getTopicById(topicId);
      if (topic == null) return;

      final snapshot = await _captureSnapshot();
      final outcome = outcomeFor(topic);

      await db.updateTriage(
        id: topic.id,
        status: outcome.status,
        revisionStage: outcome.revisionStage,
        assignedDate: outcome.assignedDate,
        completedAt: outcome.completedAt,
      );

      await _rebalance(startDate: startDate);
      _undoSnapshot = snapshot;
      notifyListeners();
    });
  }

  Future<TriageSnapshot> _captureSnapshot() async {
    final rows = await db.getAllTopicsSorted();
    return TriageSnapshot([
      for (final r in rows)
        TopicRowState(
          id: r.id,
          status: r.status,
          revisionStage: r.revisionStage,
          assignedDate: r.assignedDate,
          completedAt: r.completedAt,
        ),
    ]);
  }

  /// Recalculates every unfinished topic, writes the dates, updates the overload
  /// flag, and refreshes notifications.
  Future<void> _rebalance({DateTime? startDate}) async {
    final unfinished = await db.getUnfinishedTopics();
    final result = scheduler.recalculateSchedule(
      topics: unfinished,
      settings: _settings,
      today: _today,
      startDate: startDate,
    );
    await db.updateScheduleDates(result.assignments);
    _overloaded = result.isScheduleOverloaded;
    await _refreshNotifications();
  }

  Future<void> _refreshNotifications() => notifications.rescheduleNext7Days(
        db: db,
        settings: _settings,
        now: _clock(),
      );

  /// Serializes every operation. A failed task still reports its error to the
  /// caller, but it does not block later tasks.
  Future<T> _enqueue<T>(Future<T> Function() task) {
    final run = _queue.then((_) => task());
    _queue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  ScheduleSettings _sanitize(ScheduleSettings s) {
    final buffer = s.revisionBufferPercent;
    return s.copyWith(
      examDate: normalizeDate(s.examDate),
      dailyNewTopicCap: _clampInt(s.dailyNewTopicCap, 1, 6),
      dailyReviewCap: _clampInt(s.dailyReviewCap, 1, 10),
      notificationHour: _clampInt(s.notificationHour, 0, 23),
      notificationMinute: _clampInt(s.notificationMinute, 0, 59),
      revisionBufferPercent:
          buffer < 0.10 ? 0.10 : (buffer > 0.40 ? 0.40 : buffer),
    );
  }

  static int _clampInt(int value, int min, int max) =>
      value < min ? min : (value > max ? max : value);

  Future<ScheduleSettings> _loadSettings() async {
    final defaults = ScheduleSettings.defaults(now: _clock());
    final examRaw = await _prefs.getString(_kExamDate);

    if (examRaw == null) {
      await _saveSettings(defaults);
      return defaults;
    }

    final loaded = ScheduleSettings(
      examDate: DateTime.tryParse(examRaw) ?? defaults.examDate,
      notificationHour:
          await _prefs.getInt(_kNotifHour) ?? defaults.notificationHour,
      notificationMinute:
          await _prefs.getInt(_kNotifMinute) ?? defaults.notificationMinute,
      dailyNewTopicCap: await _prefs.getInt(_kNewCap) ?? defaults.dailyNewTopicCap,
      dailyReviewCap: await _prefs.getInt(_kReviewCap) ?? defaults.dailyReviewCap,
      catchUpWeekday: await _prefs.getInt(_kCatchUp) ?? defaults.catchUpWeekday,
      revisionBufferPercent:
          await _prefs.getDouble(_kBuffer) ?? defaults.revisionBufferPercent,
      panicMode: await _prefs.getBool(_kPanic) ?? defaults.panicMode,
    );
    return _sanitize(loaded);
  }

  Future<void> _saveSettings(ScheduleSettings s) async {
    await _prefs.setString(
      _kExamDate,
      normalizeDate(s.examDate).toIso8601String(),
    );
    await _prefs.setInt(_kNotifHour, s.notificationHour);
    await _prefs.setInt(_kNotifMinute, s.notificationMinute);
    await _prefs.setInt(_kNewCap, s.dailyNewTopicCap);
    await _prefs.setInt(_kReviewCap, s.dailyReviewCap);
    await _prefs.setInt(_kCatchUp, s.catchUpWeekday);
    await _prefs.setDouble(_kBuffer, s.revisionBufferPercent);
    await _prefs.setBool(_kPanic, s.panicMode);
  }
}
