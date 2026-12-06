import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/theme.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/pages/conflict_resolution_page.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ConflictResolutionPage Widget Tests', () {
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
          home: const ConflictResolutionPage(),
        ),
      );
    }

    Future<void> cleanUpWidget(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('shows empty state when no unresolved conflicts exist', (
      tester,
    ) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('Resolve Sync Conflicts'), findsOneWidget);
      expect(find.text('All sync conflicts resolved'), findsOneWidget);

      await cleanUpWidget(tester);
    });

    testWidgets(
      'renders side-by-side diff and resolves conflict with Keep Local',
      (tester) async {
        final now = DateTime.utc(2026, 12, 6);
        await db.taskDao.insertTask(
          TasksTableCompanion.insert(
            id: 'task-42',
            title: 'Local Task Title',
            description: const Value('Local edit'),
            isCompleted: const Value(false),
            createdAt: now,
            updatedAt: now,
            syncStatus: const Value('conflict'),
            localRevision: const Value(2),
            remoteRevision: const Value(3),
          ),
        );
        await db.conflictDao.insertConflict(
          ConflictsTableCompanion.insert(
            id: 'conflict-1',
            taskId: 'task-42',
            operationId: 'op-1',
            localTitle: 'Local Task Title',
            localDescription: const Value('Local edit'),
            localIsCompleted: false,
            localRevision: 2,
            serverTitle: 'Server Task Title',
            serverDescription: const Value('Server edit'),
            serverIsCompleted: true,
            serverRevision: 3,
            detectedAt: now,
          ),
        );

        await tester.pumpWidget(createTestWidget());
        await tester.pumpAndSettle();

        expect(find.text('Local Task Title'), findsOneWidget);
        expect(find.text('Server Task Title'), findsOneWidget);
        expect(find.text('Keep Local'), findsOneWidget);
        expect(find.text('Merge'), findsOneWidget);
        expect(find.text('Accept Server'), findsOneWidget);

        await tester.tap(find.text('Keep Local'));
        await tester.pumpAndSettle();

        expect(find.text('All sync conflicts resolved'), findsOneWidget);

        await cleanUpWidget(tester);
      },
    );
  });
}
