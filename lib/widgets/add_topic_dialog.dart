// lib/widgets/add_topic_dialog.dart
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../data/database.dart';

/// Modal for adding or editing one micro-topic.
/// Returns a [TopicsCompanion] on save, or null on cancel. The caller decides
/// whether to call `addTopic` or `updateTopic`.
class AddTopicDialog extends StatefulWidget {
  const AddTopicDialog({super.key, this.existing});

  final Topic? existing;

  static Future<TopicsCompanion?> show(BuildContext context, {Topic? existing}) {
    return showDialog<TopicsCompanion>(
      context: context,
      builder: (_) => AddTopicDialog(existing: existing),
    );
  }

  @override
  State<AddTopicDialog> createState() => _AddTopicDialogState();
}

class _AddTopicDialogState extends State<AddTopicDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _subject;
  late final TextEditingController _chapter;
  late final TextEditingController _title;
  late final TextEditingController _note;
  late int _yield;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _subject = TextEditingController(text: e?.subject ?? '');
    _chapter = TextEditingController(text: e?.chapter ?? '');
    _title = TextEditingController(text: e?.topicTitle ?? '');
    _note = TextEditingController(text: e?.sourceNote ?? '');
    _yield = e?.yieldLevel ?? yieldMedium;
  }

  @override
  void dispose() {
    _subject.dispose();
    _chapter.dispose();
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  String? _requiredField(String? value) {
    if (value == null || value.trim().isEmpty) return 'Required';
    return null;
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    final subject = _subject.text.trim();
    final chapter = _chapter.text.trim();
    final title = _title.text.trim();
    final note = _note.text.trim();
    final sourceNote = note.isEmpty ? null : note;

    final existing = widget.existing;
    final companion = existing == null
        ? TopicsCompanion.insert(
            subject: subject,
            chapter: chapter,
            topicTitle: title,
            yieldLevel: Value(_yield),
            sourceNote: Value(sourceNote),
          )
        : TopicsCompanion(
            id: Value(existing.id),
            subject: Value(subject),
            chapter: Value(chapter),
            topicTitle: Value(title),
            yieldLevel: Value(_yield),
            sourceNote: Value(sourceNote),
          );

    Navigator.of(context).pop(companion);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;

    return AlertDialog(
      title: Text(isEdit ? 'Edit topic' : 'Add topic'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _subject,
                decoration: const InputDecoration(labelText: 'Subject'),
                textCapitalization: TextCapitalization.words,
                validator: _requiredField,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _chapter,
                decoration: const InputDecoration(labelText: 'Chapter'),
                textCapitalization: TextCapitalization.words,
                validator: _requiredField,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _title,
                decoration: const InputDecoration(labelText: 'Micro-topic (30–60 min)'),
                validator: _requiredField,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _note,
                decoration: const InputDecoration(
                  labelText: 'Source pointer (optional)',
                  hintText: 'e.g. Textbook p. 310 or https://…',
                ),
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 16),
              Text('Yield', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: yieldHigh, label: Text('High')),
                  ButtonSegment(value: yieldMedium, label: Text('Med')),
                  ButtonSegment(value: yieldLow, label: Text('Low')),
                ],
                selected: {_yield},
                onSelectionChanged: (selection) {
                  setState(() => _yield = selection.first);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(isEdit ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}
