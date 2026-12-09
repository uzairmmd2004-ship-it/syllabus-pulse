// lib/widgets/topic_card.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/database.dart';

/// Actionable study card with a source pointer and end-of-day triage buttons.
class TopicCard extends StatelessWidget {
  const TopicCard({
    super.key,
    required this.topic,
    required this.onDone,
    required this.onPartial,
    required this.onCarryOver,
  });

  final Topic topic;
  final VoidCallback onDone;
  final VoidCallback onPartial;
  final VoidCallback onCarryOver;

  static String yieldLabel(int level) => switch (level) {
        yieldHigh => 'High',
        yieldMedium => 'Med',
        _ => 'Low',
      };

  static String stageLabel(Topic topic) {
    if (topic.status == statusPartial) return 'Partial';
    return switch (topic.revisionStage) {
      stageFresh => 'New',
      stage3Day => '3d Review',
      stage7Day => '7d Review',
      _ => '21d Review',
    };
  }

  static bool isWebLink(String? note) =>
      note != null && (note.startsWith('http://') || note.startsWith('https://'));

  static Future<void> _openLink(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.tryParse(url);
    if (uri == null) {
      messenger.showSnackBar(const SnackBar(content: Text('That link is not valid.')));
      return;
    }
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) {
        messenger.showSnackBar(
          const SnackBar(content: Text('No app is available to open this link.')),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = topic.sourceNote;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Chip(
                  label: Text(topic.subject),
                  visualDensity: VisualDensity.compact,
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    yieldLabel(topic.yieldLevel),
                    style: theme.textTheme.labelMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(topic.topicTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '${topic.chapter} • ${stageLabel(topic)}',
              style: theme.textTheme.bodySmall,
            ),
            if (note != null && note.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              isWebLink(note)
                  ? ActionChip(
                      avatar: const Icon(Icons.link, size: 18),
                      label: Text(
                        note,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () => _openLink(context, note),
                    )
                  : Chip(
                      avatar: const Icon(Icons.bookmark_outline, size: 18),
                      label: Text(note),
                    ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    onDone();
                  },
                  child: const Text('Done'),
                ),
                OutlinedButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    onPartial();
                  },
                  child: const Text('Partial'),
                ),
                OutlinedButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    onCarryOver();
                  },
                  child: const Text('Carry Over'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
