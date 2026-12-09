// lib/services/scheduler_service.dart
import '../data/database.dart';
import '../models/schedule_settings.dart';

/// Output of a full recalculation.
class ScheduleResult {
  /// topicId -> assignedDate. A null value means the topic is currently unscheduled.
  final Map<int, DateTime?> assignments;

  /// True when new topics exceed the capacity available before the revision buffer.
  final bool isScheduleOverloaded;

  const ScheduleResult({
    required this.assignments,
    required this.isScheduleOverloaded,
  });
}

/// Field values to persist for one topic after a triage action.
class TriageOutcome {
  final int status;
  final int revisionStage;
  final DateTime? assignedDate;
  final DateTime? completedAt;

  const TriageOutcome({
    required this.status,
    required this.revisionStage,
    required this.assignedDate,
    required this.completedAt,
  });
}

/// Pure Dart scheduling and spaced-repetition engine. No I/O, no Flutter imports.
class SchedulerService {
  const SchedulerService();

  static const int _intervalStage1Days = 3;
  static const int _intervalStage2Days = 7;
  static const int _intervalStage3Days = 21;

  /// Recalculates `assignedDate` for every unfinished topic.
  ///
  /// [today] determines the buffer window and overload math.
  /// [startDate] is the first day that may receive assignments (defaults to [today]).
  /// Overdue reviews roll forward to the start date without being labeled overdue.
  ScheduleResult recalculateSchedule({
    required List<Topic> topics,
    required ScheduleSettings settings,
    required DateTime today,
    DateTime? startDate,
  }) {
    final t = normalizeDate(today);
    final requested = normalizeDate(startDate ?? today);
    final start = requested.isBefore(t) ? t : requested;

    final exam = normalizeDate(settings.examDate);
    final lastStudyDay = exam.subtract(const Duration(days: 1));
    // Never place anything after the exam. If the start is already at or past
    // the last study day, pin everything to the start date.
    final ceiling = lastStudyDay.isBefore(start) ? start : lastStudyDay;

    final reviewCap = settings.dailyReviewCap < 1 ? 1 : settings.dailyReviewCap;
    final newCap = settings.dailyNewTopicCap < 1 ? 1 : settings.dailyNewTopicCap;

    final assignments = <int, DateTime?>{};
    final reviews = <Topic>[];
    final newTopics = <Topic>[];

    for (final topic in topics) {
      if (topic.status == statusMastered) continue;

      if (topic.revisionStage > stageFresh) {
        reviews.add(topic);
      } else if (settings.panicMode && topic.yieldLevel == yieldLow) {
        // Hidden while Panic Mode is on. Clear any stale date.
        assignments[topic.id] = null;
      } else {
        newTopics.add(topic);
      }
    }

    // ---- 1. Scheduled reviews keep their spaced-repetition date ----
    reviews.sort((a, b) {
      final byDate = _dateOrStart(a, start).compareTo(_dateOrStart(b, start));
      if (byDate != 0) return byDate;
      final byStage = b.revisionStage.compareTo(a.revisionStage);
      if (byStage != 0) return byStage;
      return a.id.compareTo(b.id);
    });

    final reviewLoad = <DateTime, int>{};
    for (final review in reviews) {
      var day = _dateOrStart(review, start);
      if (day.isAfter(ceiling)) day = ceiling;

      // Spill forward when a day already holds dailyReviewCap reviews.
      while (day.isBefore(ceiling) && (reviewLoad[day] ?? 0) >= reviewCap) {
        day = day.add(const Duration(days: 1));
      }
      reviewLoad[day] = (reviewLoad[day] ?? 0) + 1;
      assignments[review.id] = day;
    }

    // ---- 2. New and partial topics fill the pre-buffer window ----
    newTopics.sort((a, b) {
      final ap = a.status == statusPartial ? 0 : 1;
      final bp = b.status == statusPartial ? 0 : 1;
      if (ap != bp) return ap.compareTo(bp);
      final byYield = a.yieldLevel.compareTo(b.yieldLevel);
      if (byYield != 0) return byYield;
      return a.id.compareTo(b.id);
    });

    final totalDays = exam.difference(t).inDays;
    final bufferDays = (totalDays * settings.revisionBufferPercent).round();
    var deadline = exam.subtract(Duration(days: bufferDays));
    if (deadline.isAfter(lastStudyDay)) deadline = lastStudyDay;

    final studyDays = <DateTime>[];
    for (var d = start; !d.isAfter(deadline); d = d.add(const Duration(days: 1))) {
      if (d.weekday != settings.catchUpWeekday) studyDays.add(d);
    }

    var overloaded = false;

    if (newTopics.isNotEmpty && studyDays.isEmpty) {
      // No study day exists before the buffer. Fall back to the start day only,
      // so topics stay visible, and flag the overload. Never spill past the exam.
      overloaded = true;
      if (!start.isAfter(lastStudyDay)) studyDays.add(start);
    }

    if (studyDays.isEmpty) {
      for (final topic in newTopics) {
        assignments[topic.id] = null;
      }
    } else {
      final slots = studyDays.length * newCap;
      overloaded = overloaded || newTopics.length > slots;

      // When overloaded, raise the per-day quota evenly instead of spilling
      // into the revision buffer.
      final perDay = overloaded
          ? (newTopics.length / studyDays.length).ceil()
          : newCap;

      var index = 0;
      for (final day in studyDays) {
        for (var k = 0; k < perDay && index < newTopics.length; k++) {
          assignments[newTopics[index].id] = day;
          index++;
        }
      }
    }

    return ScheduleResult(
      assignments: assignments,
      isScheduleOverloaded: overloaded,
    );
  }

  // ---------------------------------------------------------------------------
  // Triage outcomes. These compute the field values only. The provider persists
  // them with db.updateTriage and then runs recalculateSchedule.
  // ---------------------------------------------------------------------------

  /// Done: advances the spaced-repetition stage. Stage 3 completion masters the topic.
  /// Next dates are clamped to the day before the exam.
  TriageOutcome completeTopic({
    required Topic topic,
    required ScheduleSettings settings,
    required DateTime today,
    DateTime? now,
  }) {
    final t = normalizeDate(today);
    final lastStudyDay =
        normalizeDate(settings.examDate).subtract(const Duration(days: 1));
    DateTime clamp(DateTime d) => d.isAfter(lastStudyDay) ? lastStudyDay : d;

    switch (topic.revisionStage) {
      case stageFresh:
        return TriageOutcome(
          status: statusPending,
          revisionStage: stage3Day,
          assignedDate: clamp(t.add(const Duration(days: _intervalStage1Days))),
          completedAt: null,
        );
      case stage3Day:
        return TriageOutcome(
          status: statusPending,
          revisionStage: stage7Day,
          assignedDate: clamp(t.add(const Duration(days: _intervalStage2Days))),
          completedAt: null,
        );
      case stage7Day:
        return TriageOutcome(
          status: statusPending,
          revisionStage: stage21Day,
          assignedDate: clamp(t.add(const Duration(days: _intervalStage3Days))),
          completedAt: null,
        );
      default:
        return TriageOutcome(
          status: statusMastered,
          revisionStage: topic.revisionStage,
          assignedDate: null,
          completedAt: now ?? DateTime.now(),
        );
    }
  }

  /// Partial: keeps the stage, marks the topic partial, and targets tomorrow.
  /// The provider then recalculates from tomorrow.
  TriageOutcome partialOutcome({
    required Topic topic,
    required DateTime today,
  }) {
    return TriageOutcome(
      status: statusPartial,
      revisionStage: topic.revisionStage,
      assignedDate: normalizeDate(today).add(const Duration(days: 1)),
      completedAt: null,
    );
  }

  /// Carry Over: clears the date and keeps the stage. The provider recalculates
  /// from tomorrow so the topic shifts forward with no visible backlog.
  TriageOutcome carryOverOutcome({required Topic topic}) {
    return TriageOutcome(
      status: statusPending,
      revisionStage: topic.revisionStage,
      assignedDate: null,
      completedAt: null,
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// A topic's target date, normalized, rolled forward to [start] if overdue.
  static DateTime _dateOrStart(Topic topic, DateTime start) {
    final d = topic.assignedDate;
    if (d == null) return start;
    final normalized = normalizeDate(d);
    return normalized.isBefore(start) ? start : normalized;
  }
}
