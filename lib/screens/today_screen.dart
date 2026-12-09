// lib/screens/today_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/database.dart';
import '../providers/study_provider.dart';
import '../widgets/topic_card.dart';

class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<StudyProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SummaryCard(provider: provider),
          const SizedBox(height: 16),
          StreamBuilder<List<Topic>>(
            stream: provider.todayQueue,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              final topics = snapshot.data!;
              if (topics.isEmpty) return const _CatchUpCard();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    "Today's queue (${topics.length})",
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final topic in topics)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TopicCard(
                        topic: topic,
                        onDone: () => _run(
                          context,
                          () => provider.markTopicDone(topic.id),
                          'Nice work. Topic moved to its next review.',
                        ),
                        onPartial: () => _run(
                          context,
                          () => provider.markTopicPartial(topic.id),
                          'Marked partial. It returns tomorrow.',
                        ),
                        onCarryOver: () => _run(
                          context,
                          () => provider.carryOverTopic(topic.id),
                          'Carried over to a later day.',
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// Runs one triage action, then shows a confirmation with Undo when available.
  static Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String message,
  ) async {
    final provider = context.read<StudyProvider>();
    final messenger = ScaffoldMessenger.of(context);

    try {
      await action();
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save that change: $e')),
      );
      return;
    }

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: provider.canUndo
            ? SnackBarAction(
                label: 'Undo',
                onPressed: () {
                  provider.undoLastTriage();
                },
              )
            : null,
      ),
    );
  }
}

/// Days remaining, overall progress, Panic Mode toggle, and the overload banner.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.provider});

  final StudyProvider provider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = provider.daysUntilExam;

    final daysText = days > 0
        ? '$days ${days == 1 ? 'day' : 'days'} until exam'
        : days == 0
            ? 'Exam is today'
            : 'Exam date has passed. Update it in Settings.';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(daysText, style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            StreamBuilder<List<Topic>>(
              stream: provider.allTopicsStream,
              builder: (context, snapshot) {
                final all = snapshot.data ?? const <Topic>[];
                final total = all.length;
                final mastered =
                    all.where((t) => t.status == statusMastered).length;
                final progress = total == 0 ? 0.0 : mastered / total;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 6),
                    Text(
                      '$mastered of $total topics mastered',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                );
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Panic Mode'),
              subtitle: const Text('High-Yield & Reviews Only'),
              value: provider.settings.panicMode,
              onChanged: (value) => provider.updateSettings(
                provider.settings.copyWith(panicMode: value),
              ),
            ),
            if (provider.isScheduleOverloaded) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Colors.amber.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Your schedule is dense. Consider extending the exam date '
                        'or raising your pace for a gentler plan.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Colors.amber.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown when today's queue is empty. Offers to pull the next topic early.
class _CatchUpCard extends StatelessWidget {
  const _CatchUpCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(Icons.celebration_outlined,
                size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text('Nothing scheduled today',
                style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Enjoy the breathing room, or get ahead on the next topic.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final provider = context.read<StudyProvider>();
                try {
                  final pulled = await provider.studyNextTopicEarly();
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(pulled
                          ? 'Pulled the next topic into today.'
                          : 'No pending topics left to pull.'),
                    ),
                  );
                } catch (e) {
                  messenger.showSnackBar(
                    SnackBar(content: Text('Could not pull a topic: $e')),
                  );
                }
              },
              child: const Text('Study Next Topic Early'),
            ),
          ],
        ),
      ),
    );
  }
}
