// lib/main.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/database.dart';
import 'providers/study_provider.dart';
import 'screens/main_shell.dart';
import 'services/notification_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final provider = StudyProvider(
    db: AppDatabase(),
    prefs: SharedPreferencesAsync(),
    notifications: NotificationService(),
  );

  // Init runs in the background. The provider queues any resume refresh that
  // arrives before init finishes, so the order stays correct.
  unawaited(
    provider.init().catchError((Object error, StackTrace stack) {
      debugPrint('StudyProvider init failed: $error\n$stack');
    }),
  );

  runApp(SyllabusPulseApp(provider: provider));
}

class SyllabusPulseApp extends StatefulWidget {
  const SyllabusPulseApp({super.key, required this.provider});

  final StudyProvider provider;

  @override
  State<SyllabusPulseApp> createState() => _SyllabusPulseAppState();
}

class _SyllabusPulseAppState extends State<SyllabusPulseApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// On every return to the foreground, refresh the date (midnight rollover)
  /// and keep the 7-day notification window current.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        widget.provider.refreshOnResume().catchError((Object error, StackTrace stack) {
          debugPrint('Resume refresh failed: $error\n$stack');
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<StudyProvider>.value(
      value: widget.provider,
      child: MaterialApp(
        title: 'SyllabusPulse',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF2E7D6B),
          ),
        ),
        home: const MainShell(),
      ),
    );
  }
}
