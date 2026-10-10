import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/theme.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/pages/task_list_page.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TaskListPage Widget Tests', () {
    late AppDatabase db;
    late FakeRemoteApiClient apiClient;
    late FakeConnectivityMonitor connectivityMonitor;

    setUp(() {
      db = AppDatabase.inMemory();
      apiClient = FakeRemoteApiClient(latency: Duration.zero);
      connectivityMonitor = FakeConnectivityMonitor(initialConnected: true);
    });

    tearDown(() async {
      await db.close();
    });

    Widget createTestWidget() {
      return ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          remoteApiClientProvider.overrideWithValue(apiClient),
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const TaskListPage(),
        ),
      );
    }

    Future<void> cleanUpWidget(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('renders empty state when no tasks exist', (tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('Offline-First Tasks'), findsOneWidget);
      expect(find.text('No tasks found'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);

      await cleanUpWidget(tester);
    });

    testWidgets(
      'creates a task locally through modal dialog and renders it in list',
      (tester) async {
        await tester.pumpWidget(createTestWidget());
        await tester.pumpAndSettle();

        // Tap FAB to open modal
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();

        // Dialog is visible
        expect(find.text('New Task'), findsOneWidget);

        // Enter title
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'),
          'Test Widget Task',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Description (optional)'),
          'Test widget description',
        );

        // Submit
        await tester.tap(find.widgetWithText(FilledButton, 'Create Task'));
        await tester.pumpAndSettle();

        // Dialog dismissed, task appears in list
        expect(find.text('Test Widget Task'), findsOneWidget);
        expect(find.text('Test widget description'), findsOneWidget);

        await cleanUpWidget(tester);
      },
    );

    testWidgets('deletes a task when delete icon is tapped', (tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      // Add a task
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title *'),
        'Task To Delete',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create Task'));
      await tester.pumpAndSettle();

      expect(find.text('Task To Delete'), findsOneWidget);

      // Tap delete icon
      await tester.tap(find.byTooltip('Delete task'));
      await tester.pumpAndSettle();

      // Task is removed from list view
      expect(find.text('Task To Delete'), findsNothing);
      expect(find.text('No tasks found'), findsOneWidget);

      await cleanUpWidget(tester);
    });

    testWidgets('manual sync button triggers sync without crashing', (
      tester,
    ) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      final syncButton = find.byTooltip('Sync now');
      expect(syncButton, findsOneWidget);

      await tester.tap(syncButton);
      await tester.pumpAndSettle();

      expect(find.text('Offline-First Tasks'), findsOneWidget);

      await cleanUpWidget(tester);
    });
  });
}
