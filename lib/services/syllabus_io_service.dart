// lib/services/syllabus_io_service.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';

/// JSON import, export, and sample seeding for the syllabus.
///
/// Import accepts either a root array `[ {...} ]` or an object wrapper
/// `{ "topics": [ {...} ] }`. Export writes the wrapper form.
class SyllabusIoService {
  SyllabusIoService._();

  static const String formatTag = 'syllabuspulse-v1';
  static const int _maxFileBytes = 5 * 1024 * 1024;

  /// Guards against a second sample load while the first is still running.
  static bool _sampleInFlight = false;

  // ---------------------------------------------------------------------------
  // Public API (signatures match syllabus_screen.dart)
  // ---------------------------------------------------------------------------

  /// Opens a file picker, parses the chosen JSON, and passes the drafts to
  /// [importDrafts]. Returns the number imported, or null if the user cancelled.
  /// Throws [FormatException] with a user-readable message on bad input.
  static Future<int?> importJsonFile({
    required Future<int> Function(List<TopicDraft> drafts) importDrafts,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;

    final file = result.files.single;
    Uint8List? bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null) {
      throw const FormatException('Could not read the selected file.');
    }
    if (bytes.length > _maxFileBytes) {
      throw const FormatException('The file is larger than 5 MB.');
    }

    final drafts = parseDrafts(bytes);
    return importDrafts(drafts);
  }

  /// Serializes every topic from [exportTopics] and saves it through the system
  /// file picker. The bytes are passed directly, so Android 11+ scoped storage
  /// needs no legacy storage permission. Returns the saved path, or null if
  /// the user cancelled.
  static Future<String?> exportJsonFile({
    required Future<List<Topic>> Function() exportTopics,
  }) async {
    final topics = await exportTopics();
    final jsonString = encodeTopics(topics);
    final bytes = Uint8List.fromList(utf8.encode(jsonString));
    final stamp = DateFormat('yyyyMMdd').format(DateTime.now());

    return FilePicker.platform.saveFile(
      dialogTitle: 'Export syllabus',
      fileName: 'syllabus_pulse_$stamp.json',
      type: FileType.custom,
      allowedExtensions: const ['json'],
      bytes: bytes,
    );
  }

  /// Passes the built-in 12-topic sample syllabus to [importDrafts].
  /// Returns the number imported. A second call while one is still running
  /// returns 0 instead of inserting duplicates.
  static Future<int> loadSampleSyllabus({
    required Future<int> Function(List<TopicDraft> drafts) importDrafts,
  }) async {
    if (_sampleInFlight) return 0;
    _sampleInFlight = true;
    try {
      return await importDrafts(List<TopicDraft>.of(_sampleTopics));
    } finally {
      _sampleInFlight = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Encoding and parsing (public for testing)
  // ---------------------------------------------------------------------------

  /// Encodes topics in the wrapper format. Only authoring fields are exported,
  /// so an export can be re-imported without carrying schedule state.
  static String encodeTopics(List<Topic> topics) {
    final payload = <String, dynamic>{
      'format': formatTag,
      'exportedAt': DateTime.now().toIso8601String(),
      'topics': [
        for (final t in topics)
          <String, dynamic>{
            'subject': t.subject,
            'chapter': t.chapter,
            'topicTitle': t.topicTitle,
            'yieldLevel': t.yieldLevel,
            'sourceNote': t.sourceNote,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Parses raw file bytes into drafts. Accepts a root array or an object with
  /// a "topics" array. Unknown keys are ignored.
  static List<TopicDraft> parseDrafts(Uint8List bytes) {
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('The file is not valid UTF-8 text.');
    }

    // Strip a byte-order mark that some editors add.
    text = text.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) {
      throw const FormatException('The file is empty.');
    }

    final Object? root;
    try {
      root = jsonDecode(text);
    } on FormatException catch (e) {
      throw FormatException('Invalid JSON: ${e.message}');
    }

    final List<dynamic> items = switch (root) {
      List<dynamic> list => list,
      Map<String, dynamic> map when map['topics'] is List =>
        map['topics'] as List<dynamic>,
      _ => throw const FormatException(
          'Expected a JSON array, or an object with a "topics" array.',
        ),
    };

    if (items.isEmpty) {
      throw const FormatException('No topics found in the file.');
    }

    final drafts = <TopicDraft>[];
    for (var i = 0; i < items.length; i++) {
      drafts.add(_parseItem(items[i], i));
    }
    return drafts;
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static TopicDraft _parseItem(Object? raw, int index) {
    final where = 'Topic ${index + 1}';
    if (raw is! Map) {
      throw FormatException('$where must be a JSON object.');
    }
    final map = Map<String, dynamic>.from(raw);

    return TopicDraft(
      subject: _requiredString(map, 'subject', where),
      chapter: _requiredString(map, 'chapter', where),
      topicTitle: _requiredString(map, 'topicTitle', where, alias: 'title'),
      yieldLevel: _parseYield(map['yieldLevel'], where),
      sourceNote: _optionalString(map['sourceNote']),
    );
  }

  static String _requiredString(
    Map<String, dynamic> map,
    String key,
    String where, {
    String? alias,
  }) {
    final value = map[key] ?? (alias == null ? null : map[alias]);
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('$where is missing a non-empty "$key".');
    }
    return value.trim();
  }

  /// Accepts 1-3, or "high"/"medium"/"low" and common abbreviations.
  /// Missing values default to medium.
  static int _parseYield(Object? value, String where) {
    if (value == null) return yieldMedium;

    if (value is int && value >= yieldHigh && value <= yieldLow) {
      return value;
    }

    if (value is String) {
      switch (value.trim().toLowerCase()) {
        case 'high':
        case 'h':
        case '1':
          return yieldHigh;
        case 'medium':
        case 'med':
        case 'm':
        case '2':
          return yieldMedium;
        case 'low':
        case 'l':
        case '3':
          return yieldLow;
      }
    }

    throw FormatException(
      '$where has an invalid "yieldLevel". Use 1-3 or high/medium/low.',
    );
  }

  static String? _optionalString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  // ---------------------------------------------------------------------------
  // Built-in sample syllabus (12 micro-topics, multi-subject)
  // ---------------------------------------------------------------------------

  static const List<TopicDraft> _sampleTopics = [
    TopicDraft(
      subject: 'Pathology',
      chapter: 'Cardiovascular System',
      topicTitle: 'Heart Failure Pathophysiology & Drugs',
      yieldLevel: yieldHigh,
      sourceNote: 'Textbook p. 310',
    ),
    TopicDraft(
      subject: 'Pathology',
      chapter: 'Cardiovascular System',
      topicTitle: 'Valvular Heart Disease & Murmurs',
      yieldLevel: yieldHigh,
      sourceNote: 'https://example.com/murmurs-lecture',
    ),
    TopicDraft(
      subject: 'Pathology',
      chapter: 'Cardiovascular System',
      topicTitle: 'Atherosclerosis & Ischemic Heart Disease',
      yieldLevel: yieldMedium,
      sourceNote: 'Lecture notes, week 3',
    ),
    TopicDraft(
      subject: 'Pathology',
      chapter: 'Renal System',
      topicTitle: 'Renal Tubular Acidosis',
      yieldLevel: yieldHigh,
      sourceNote: 'Textbook p. 402',
    ),
    TopicDraft(
      subject: 'Pathology',
      chapter: 'Renal System',
      topicTitle: 'Nephrotic vs Nephritic Syndrome',
      yieldLevel: yieldHigh,
      sourceNote: 'https://example.com/renal-video',
    ),
    TopicDraft(
      subject: 'Pharmacology',
      chapter: 'Autonomic Drugs',
      topicTitle: 'Cholinergic Agonists & Antagonists',
      yieldLevel: yieldMedium,
      sourceNote: 'Pharmacology notes ch. 7',
    ),
    TopicDraft(
      subject: 'Pharmacology',
      chapter: 'Autonomic Drugs',
      topicTitle: 'Adrenergic Receptor Subtypes',
      yieldLevel: yieldHigh,
      sourceNote: 'Textbook p. 118',
    ),
    TopicDraft(
      subject: 'Pharmacology',
      chapter: 'Autonomic Drugs',
      topicTitle: 'Antihypertensive Drug Classes',
      yieldLevel: yieldMedium,
    ),
    TopicDraft(
      subject: 'Pharmacology',
      chapter: 'Antimicrobials',
      topicTitle: 'Beta-Lactam Mechanisms of Action',
      yieldLevel: yieldMedium,
      sourceNote: 'Flashcard deck A',
    ),
    TopicDraft(
      subject: 'Pharmacology',
      chapter: 'Antimicrobials',
      topicTitle: 'Aminoglycoside Toxicity',
      yieldLevel: yieldLow,
    ),
    TopicDraft(
      subject: 'Microbiology',
      chapter: 'Bacteriology',
      topicTitle: 'Gram-Positive Cocci Identification',
      yieldLevel: yieldMedium,
      sourceNote: 'Lab manual p. 22',
    ),
    TopicDraft(
      subject: 'Microbiology',
      chapter: 'Bacteriology',
      topicTitle: 'Mycobacterium tuberculosis Basics',
      yieldLevel: yieldLow,
      sourceNote: 'https://example.com/tb-primer',
    ),
  ];
}
