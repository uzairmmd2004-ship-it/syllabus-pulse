// lib/models/schedule_settings.dart
import 'package:flutter/foundation.dart';

/// User-configurable scheduling preferences. Immutable; use [copyWith] to change.
@immutable
class ScheduleSettings {
  final DateTime examDate;
  final int notificationHour;   // 0-23
  final int notificationMinute; // 0-59
  final int dailyNewTopicCap;   // 1-6
  final int dailyReviewCap;     // 1-10
  final int catchUpWeekday;     // DateTime.monday..sunday (1-7), or 0 for none
  final double revisionBufferPercent; // 0.10 - 0.40
  final bool panicMode;

  const ScheduleSettings({
    required this.examDate,
    this.notificationHour = 7,
    this.notificationMinute = 0,
    this.dailyNewTopicCap = 2,
    this.dailyReviewCap = 2,
    this.catchUpWeekday = DateTime.sunday,
    this.revisionBufferPercent = 0.25,
    this.panicMode = false,
  });

  /// Default settings: exam 90 days from today (normalized to local midnight).
  factory ScheduleSettings.defaults({DateTime? now}) {
    final today = now ?? DateTime.now();
    return ScheduleSettings(
      examDate: DateTime(today.year, today.month, today.day).add(const Duration(days: 90)),
    );
  }

  ScheduleSettings copyWith({
    DateTime? examDate,
    int? notificationHour,
    int? notificationMinute,
    int? dailyNewTopicCap,
    int? dailyReviewCap,
    int? catchUpWeekday,
    double? revisionBufferPercent,
    bool? panicMode,
  }) {
    return ScheduleSettings(
      examDate: examDate ?? this.examDate,
      notificationHour: notificationHour ?? this.notificationHour,
      notificationMinute: notificationMinute ?? this.notificationMinute,
      dailyNewTopicCap: dailyNewTopicCap ?? this.dailyNewTopicCap,
      dailyReviewCap: dailyReviewCap ?? this.dailyReviewCap,
      catchUpWeekday: catchUpWeekday ?? this.catchUpWeekday,
      revisionBufferPercent: revisionBufferPercent ?? this.revisionBufferPercent,
      panicMode: panicMode ?? this.panicMode,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScheduleSettings &&
      other.examDate == examDate &&
      other.notificationHour == notificationHour &&
      other.notificationMinute == notificationMinute &&
      other.dailyNewTopicCap == dailyNewTopicCap &&
      other.dailyReviewCap == dailyReviewCap &&
      other.catchUpWeekday == catchUpWeekday &&
      other.revisionBufferPercent == revisionBufferPercent &&
      other.panicMode == panicMode;

  @override
  int get hashCode => Object.hash(
        examDate,
        notificationHour,
        notificationMinute,
        dailyNewTopicCap,
        dailyReviewCap,
        catchUpWeekday,
        revisionBufferPercent,
        panicMode,
      );
}
