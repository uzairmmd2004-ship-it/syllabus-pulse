// lib/screens/settings_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/schedule_settings.dart';
import '../providers/study_provider.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Live slider value while dragging. Committed to the provider on release,
  /// so each drag step does not trigger a full reschedule.
  double? _bufferDraft;

  static const List<String> _weekdayNames = [
    'None',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  Future<void> _save(StudyProvider provider, ScheduleSettings next) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.updateSettings(next);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save settings: $e')),
      );
    }
  }

  Future<void> _pickExamDate(StudyProvider provider) async {
    final settings = provider.settings;
    final today = provider.today;
    final initial = settings.examDate.isBefore(today) ? today : settings.examDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365 * 3)),
    );
    if (picked == null) return;
    await _save(provider, settings.copyWith(examDate: picked));
  }

  Future<void> _pickNotificationTime(StudyProvider provider) async {
    final settings = provider.settings;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: settings.notificationHour,
        minute: settings.notificationMinute,
      ),
    );
    if (picked == null) return;
    await _save(
      provider,
      settings.copyWith(
        notificationHour: picked.hour,
        notificationMinute: picked.minute,
      ),
    );
  }

  Future<void> _sendTest(StudyProvider provider) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final granted = await provider.requestNotificationPermission();
      if (!granted) {
        messenger.showSnackBar(const SnackBar(
          content: Text('Notifications are blocked. Enable them in Android settings.'),
        ));
        return;
      }
      await provider.sendTestNotification();
      messenger.showSnackBar(
        const SnackBar(content: Text('Test notification sent.')),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not send test notification: $e')),
      );
    }
  }

  Future<void> _confirmClear(
    StudyProvider provider, {
    required bool resetSettings,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(resetSettings ? 'Reset everything?' : 'Clear all topics?'),
        content: Text(
          resetSettings
              ? 'This deletes every topic and restores default settings. It cannot be undone.'
              : 'This deletes every topic. It cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.clearAllData(resetSettings: resetSettings);
      messenger.showSnackBar(
        const SnackBar(content: Text('Data cleared.')),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not clear data: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<StudyProvider>();
    final settings = provider.settings;
    final theme = Theme.of(context);
    final bufferValue = _bufferDraft ?? settings.revisionBufferPercent;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_outlined),
              title: const Text('Target exam date'),
              subtitle: Text(_formatDate(settings.examDate)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickExamDate(provider),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.schedule_outlined),
              title: const Text('Daily notification time'),
              subtitle: Text(_formatTime(
                settings.notificationHour,
                settings.notificationMinute,
              )),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickNotificationTime(provider),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.format_list_numbered),
              title: const Text('Daily new topic quota'),
              subtitle: const Text('New topics per study day (1–6)'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Decrease',
                    icon: const Icon(Icons.remove),
                    onPressed: settings.dailyNewTopicCap <= 1
                        ? null
                        : () => _save(
                              provider,
                              settings.copyWith(
                                dailyNewTopicCap: settings.dailyNewTopicCap - 1,
                              ),
                            ),
                  ),
                  Text('${settings.dailyNewTopicCap}',
                      style: theme.textTheme.titleMedium),
                  IconButton(
                    tooltip: 'Increase',
                    icon: const Icon(Icons.add),
                    onPressed: settings.dailyNewTopicCap >= 6
                        ? null
                        : () => _save(
                              provider,
                              settings.copyWith(
                                dailyNewTopicCap: settings.dailyNewTopicCap + 1,
                              ),
                            ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_repeat_outlined),
              title: const Text('Weekly catch-up day'),
              trailing: DropdownButton<int>(
                value: settings.catchUpWeekday,
                underline: const SizedBox.shrink(),
                items: [
                  for (var i = 0; i < _weekdayNames.length; i++)
                    DropdownMenuItem<int>(
                      value: i,
                      child: Text(_weekdayNames[i]),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  _save(provider, settings.copyWith(catchUpWeekday: value));
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.shield_outlined),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text('Revision buffer',
                            style: theme.textTheme.titleMedium),
                      ),
                      Text('${(bufferValue * 100).round()}%'),
                    ],
                  ),
                  Text(
                    'The final share of days before the exam kept for revision only.',
                    style: theme.textTheme.bodySmall,
                  ),
                  Slider(
                    min: 0.10,
                    max: 0.40,
                    divisions: 6,
                    value: bufferValue.clamp(0.10, 0.40),
                    label: '${(bufferValue * 100).round()}%',
                    onChanged: (v) => setState(() => _bufferDraft = v),
                    onChangeEnd: (v) {
                      setState(() => _bufferDraft = null);
                      _save(
                        provider,
                        settings.copyWith(revisionBufferPercent: v),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            onPressed: () => _sendTest(provider),
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Send Test Notification'),
          ),
          const SizedBox(height: 16),
          Card(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.battery_saver_outlined),
                      const SizedBox(width: 8),
                      Text('Make reminders reliable',
                          style: theme.textTheme.titleSmall),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Android can delay background notifications to save battery. '
                    'Open Settings > Apps > SyllabusPulse > Battery and set it to '
                    '"Unrestricted". Menu names vary by manufacturer.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Danger zone', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _confirmClear(provider, resetSettings: false),
            child: const Text('Clear all topics'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: () => _confirmClear(provider, resetSettings: true),
            child: const Text('Reset everything'),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  static String _formatDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  static String _formatTime(int hour, int minute) {
    final period = hour >= 12 ? 'PM' : 'AM';
    final h = hour % 12 == 0 ? 12 : hour % 12;
    return '$h:${minute.toString().padLeft(2, '0')} $period';
  }
}
