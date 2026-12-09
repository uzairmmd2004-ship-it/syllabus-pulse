// lib/data/database.dart
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// Yield levels.
const int yieldHigh = 1;
const int yieldMedium = 2;
const int yieldLow = 3;

/// Status values.
const int statusPending = 0;
const int statusPartial = 1;
const int statusMastered = 2;

/// Revision stages.
const int stageFresh = 0;
const int stage3Day = 1;
const int stage7Day = 2;
const int stage21Day = 3;

/// Normalizes any DateTime to local midnight.
DateTime normalizeDate(DateTime d) => DateTime(d.year, d.month, d.day);

@DataClassName('Topic')
class Topics extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get subject => text()();
  TextColumn get chapter => text()();
  TextColumn get topicTitle => text()();
  IntColumn get yieldLevel => integer().withDefault(const Constant(yieldMedium))();
  TextColumn get sourceNote => text().nullable()();
  IntColumn get status => integer().withDefault(const Constant(statusPending))();
  IntColumn get revisionStage => integer().withDefault(const Constant(stageFresh))();
  DateTimeColumn get assignedDate => dateTime().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
}

/// Value object for batch inserts from JSON import.
class TopicDraft {
  final String subject;
  final String chapter;
  final String topicTitle;
  final int yieldLevel;
  final String? sourceNote;

  const TopicDraft({
    required this.subject,
    required this.chapter,
    required this.topicTitle,
    this.yieldLevel = yieldMedium,
    this.sourceNote,
  });
}

@DriftDatabase(tables: [Topics])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'syllabus_pulse'));

  /// Constructor for tests, accepting any [QueryExecutor].
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          // Future schema changes go here, guarded by `from < n` checks.
        },
      );

  // ---------------------------------------------------------------------------
  // Reactive queries
  // ---------------------------------------------------------------------------

  /// Today's queue: assigned on or before today, not mastered.
  /// Ordered by revisionStage desc (reviews first), then yieldLevel asc.
  Stream<List<Topic>> watchTodayQueue({DateTime? today}) {
    final t = normalizeDate(today ?? DateTime.now());
    return (select(topics)
          ..where((tbl) =>
              tbl.assignedDate.isSmallerOrEqualValue(t) &
              tbl.status.isNotValue(statusMastered))
          ..orderBy([
            (tbl) => OrderingTerm.desc(tbl.revisionStage),
            (tbl) => OrderingTerm.asc(tbl.yieldLevel),
          ]))
        .watch();
  }

  /// All topics sorted by subject, chapter, then id.
  Future<List<Topic>> getAllTopicsSorted() {
    return (select(topics)
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.subject),
            (tbl) => OrderingTerm.asc(tbl.chapter),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .get();
  }

  /// Watch version of [getAllTopicsSorted] for reactive UI.
  Stream<List<Topic>> watchAllTopicsSorted() {
    return (select(topics)
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.subject),
            (tbl) => OrderingTerm.asc(tbl.chapter),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .watch();
  }

  /// Topics assigned to one specific calendar day (not mastered).
  Future<List<Topic>> getTopicsForDate(DateTime date) {
    final d = normalizeDate(date);
    return (select(topics)
          ..where((tbl) =>
              tbl.assignedDate.equals(d) & tbl.status.isNotValue(statusMastered))
          ..orderBy([
            (tbl) => OrderingTerm.desc(tbl.revisionStage),
            (tbl) => OrderingTerm.asc(tbl.yieldLevel),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .get();
  }

  /// All unfinished topics (status != mastered), used by the scheduler.
  Future<List<Topic>> getUnfinishedTopics() {
    return (select(topics)..where((tbl) => tbl.status.isNotValue(statusMastered)))
        .get();
  }

  /// Single topic lookup.
  Future<Topic?> getTopicById(int id) {
    return (select(topics)..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  /// Next pending, unassigned topic in syllabus order (for "Study Next Topic Early").
  Future<Topic?> getNextPendingTopic() {
    return (select(topics)
          ..where((tbl) =>
              tbl.status.equals(statusPending) &
              tbl.revisionStage.equals(stageFresh) &
              tbl.assignedDate.isNull())
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.yieldLevel),
            (tbl) => OrderingTerm.asc(tbl.id),
          ])
          ..limit(1))
        .getSingleOrNull();
  }

  // ---------------------------------------------------------------------------
  // Writes
  // ---------------------------------------------------------------------------

  /// Batch-inserts imported topics inside a single transaction.
  /// Returns the number of rows inserted.
  Future<int> insertTopicDrafts(List<TopicDraft> drafts) async {
    if (drafts.isEmpty) return 0;
    await transaction(() async {
      await batch((b) {
        b.insertAll(
          topics,
          drafts.map((d) => TopicsCompanion.insert(
                subject: d.subject,
                chapter: d.chapter,
                topicTitle: d.topicTitle,
                yieldLevel: Value(d.yieldLevel),
                sourceNote: Value(d.sourceNote),
              )),
        );
      });
    });
    return drafts.length;
  }

  /// Inserts one topic and returns its generated id.
  Future<int> insertTopic(TopicsCompanion entry) => into(topics).insert(entry);

  /// Updates triage state for one topic.
  Future<bool> updateTriage({
    required int id,
    required int status,
    required int revisionStage,
    required DateTime? assignedDate,
    required DateTime? completedAt,
  }) async {
    final rows = await (update(topics)..where((tbl) => tbl.id.equals(id))).write(
      TopicsCompanion(
        status: Value(status),
        revisionStage: Value(revisionStage),
        assignedDate: Value(assignedDate == null ? null : normalizeDate(assignedDate)),
        completedAt: Value(completedAt),
      ),
    );
    return rows > 0;
  }

  /// Writes new assignedDate values for many topics in one batch.
  /// A null value clears the assignment.
  Future<void> updateScheduleDates(Map<int, DateTime?> assignments) async {
    if (assignments.isEmpty) return;
    await transaction(() async {
      await batch((b) {
        assignments.forEach((id, date) {
          b.update(
            topics,
            TopicsCompanion(
              assignedDate: Value(date == null ? null : normalizeDate(date)),
            ),
            where: (tbl) => tbl.id.equals(id),
          );
        });
      });
    });
  }

  /// Updates editable fields of an existing topic.
  Future<bool> updateTopicDetails(TopicsCompanion entry) async {
    final rows = await (update(topics)..where((tbl) => tbl.id.equals(entry.id.value)))
        .write(entry);
    return rows > 0;
  }

  /// Deletes one topic.
  Future<int> deleteTopic(int id) {
    return (delete(topics)..where((tbl) => tbl.id.equals(id))).go();
  }

  /// Deletes every topic.
  Future<int> clearAllTopics() => delete(topics).go();
}
