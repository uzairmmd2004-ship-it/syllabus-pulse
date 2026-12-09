// lib/screens/syllabus_screen.dart
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/database.dart';
import '../providers/study_provider.dart';
import '../services/syllabus_io_service.dart';
import '../widgets/add_topic_dialog.dart';

enum SyllabusFilter { all, highYield, pending, inReview, mastered }

class SyllabusScreen extends StatefulWidget {
  const SyllabusScreen({super.key});

  @override
  State<SyllabusScreen> createState() => _SyllabusScreenState();
}

class _SyllabusScreenState extends State<SyllabusScreen> {
  String _query = '';
  SyllabusFilter _filter = SyllabusFilter.all;
  bool _busy = false;

  static String filterLabel(SyllabusFilter f) => switch (f) {
        SyllabusFilter.all => 'All',
        SyllabusFilter.highYield => 'High-Yield',
        SyllabusFilter.pending => 'Pending',
        SyllabusFilter.inReview => 'In Review',
        SyllabusFilter.mastered => 'Mastered',
      };

  bool _matches(Topic t) {
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      final hit = t.topicTitle.toLowerCase().contains(q) ||
          t.subject.toLowerCase().contains(q) ||
          t.chapter.toLowerCase().contains(q);
      if (!hit) return false;
    }
    return switch (_filter) {
      SyllabusFilter.all => true,
      SyllabusFilter.highYield => t.yieldLevel == yieldHigh,
      SyllabusFilter.pending =>
        t.status != statusMastered && t.revisionStage == stageFresh,
      SyllabusFilter.inReview =>
        t.status != statusMastered && t.revisionStage > stageFresh,
      SyllabusFilter.mastered => t.status == statusMastered,
    };
  }

  /// Subject -> chapter -> topics, preserving the incoming sort order.
  static Map<String, Map<String, List<Topic>>> _group(List<Topic> topics) {
    final out = <String, Map<String, List<Topic>>>{};
    for (final t in topics) {
      final chapters =
          out.putIfAbsent(t.subject, () => <String, List<Topic>>{});
      chapters.putIfAbsent(t.chapter, () => <Topic>[]).add(t);
    }
    return out;
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Wraps an IO action so buttons disable while it runs and errors show as a toast.
  Future<void> _withBusy(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      _toast('Import failed: ${e.message}');
    } catch (e) {
      _toast('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(StudyProvider provider) => _withBusy(() async {
        final count = await SyllabusIoService.importJsonFile(
          importDrafts: provider.importTopicDrafts,
        );
        if (count == null) return;
        _toast('Imported $count topics.');
      });

  Future<void> _export(StudyProvider provider) => _withBusy(() async {
        final path = await SyllabusIoService.exportJsonFile(
          exportTopics: provider.exportAllTopics,
        );
        if (path == null) return;
        _toast('Saved to $path');
      });

  Future<void> _loadSample(StudyProvider provider) => _withBusy(() async {
        final count = await SyllabusIoService.loadSampleSyllabus(
          importDrafts: provider.importTopicDrafts,
        );
        _toast('Loaded $count sample topics.');
      });

  Future<void> _addTopic(StudyProvider provider) async {
    final companion = await AddTopicDialog.show(context);
    if (companion == null) return;
    await provider.addTopic(companion);
  }

  Future<void> _editTopic(StudyProvider provider, Topic topic) async {
    final companion = await AddTopicDialog.show(context, existing: topic);
    if (companion == null) return;
    await provider.updateTopic(companion);
  }

  Future<void> _deleteTopic(StudyProvider provider, Topic topic) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete topic?'),
        content: Text(topic.topicTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await provider.deleteTopic(topic.id);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<StudyProvider>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Syllabus')),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add topic',
        onPressed: _busy ? null : () => _addTopic(provider),
        child: const Icon(Icons.add),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _import(provider),
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('Import JSON'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _export(provider),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Export JSON'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _loadSample(provider),
                  icon: const Icon(Icons.auto_stories_outlined),
                  label: const Text('Load Sample Syllabus'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search topics, chapters, subjects',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                for (final f in SyllabusFilter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(filterLabel(f)),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: StreamBuilder<List<Topic>>(
              stream: provider.allTopicsStream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final visible = snapshot.data!.where(_matches).toList();
                if (visible.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No topics match. Import a syllabus or add one with +.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  );
                }

                final tree = _group(visible);
                return ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    for (final subjectEntry in tree.entries)
                      ExpansionTile(
                        initiallyExpanded: true,
                        title: Text(subjectEntry.key,
                            style: theme.textTheme.titleMedium),
                        children: [
                          for (final chapterEntry
                              in subjectEntry.value.entries)
                            ExpansionTile(
                              initiallyExpanded: true,
                              tilePadding:
                                  const EdgeInsets.symmetric(horizontal: 24),
                              title: Text(chapterEntry.key,
                                  style: theme.textTheme.titleSmall),
                              children: [
                                for (final topic in chapterEntry.value)
                                  _TopicTile(
                                    topic: topic,
                                    onTap: () => _editTopic(provider, topic),
                                    onEdit: () => _editTopic(provider, topic),
                                    onDelete: () =>
                                        _deleteTopic(provider, topic),
                                  ),
                              ],
                            ),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicTile extends StatelessWidget {
  const _TopicTile({
    required this.topic,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final Topic topic;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  static IconData _statusIcon(Topic t) {
    if (t.status == statusMastered) return Icons.check_circle;
    if (t.status == statusPartial) return Icons.timelapse;
    return Icons.radio_button_unchecked;
  }

  static String _statusText(Topic t) {
    if (t.status == statusMastered) return 'Mastered';
    if (t.status == statusPartial) return 'Partial';
    if (t.revisionStage == stageFresh) return 'New';
    return 'In review';
  }

  @override
  Widget build(BuildContext context) {
    final date = topic.assignedDate;
    final scheduled = date == null
        ? 'Unscheduled'
        : 'Scheduled ${DateFormat.MMMd().format(date)}';

    return ListTile(
      contentPadding: const EdgeInsets.only(left: 40, right: 8),
      leading: Icon(_statusIcon(topic)),
      title: Text(topic.topicTitle),
      subtitle: Text('${_statusText(topic)} • $scheduled'),
      onTap: onTap,
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'edit') onEdit();
          if (value == 'delete') onDelete();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }
}
