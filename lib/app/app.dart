import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/theme.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/pages/task_list_page.dart';

/// Root application widget configuring theme, localization, and entry route.
class OfflineFirstApp extends StatelessWidget {
  const OfflineFirstApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Offline-First Starter',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      home: const TaskListPage(),
    );
  }
}
