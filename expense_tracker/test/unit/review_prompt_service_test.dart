import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/review_prompt_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ReviewPromptService', () {
    test('does not show prompt when total entries < 10', () async {
      int count = 9;
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => count,
        openStoreHandler: () async => true,
      );

      expect(await service.shouldShowPrompt(), isFalse);
    });

    test('shows prompt when total entries >= 10', () async {
      int count = 10;
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => count,
        openStoreHandler: () async => true,
      );

      expect(await service.shouldShowPrompt(), isTrue);
    });

    test('snoozes for 10 more entries on Maybe later', () async {
      int count = 10;
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => count,
        openStoreHandler: () async => true,
      );

      await service.markMaybeLater();
      expect(await service.shouldShowPrompt(), isFalse);

      count = 19;
      expect(await service.shouldShowPrompt(), isFalse);

      count = 20;
      expect(await service.shouldShowPrompt(), isTrue);
    });

    test('never shows again after Don\'t ask again', () async {
      int count = 12;
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => count,
        openStoreHandler: () async => true,
      );

      await service.markOptedOut();
      expect(await service.shouldShowPrompt(), isFalse);

      count = 50;
      expect(await service.shouldShowPrompt(), isFalse);
    });

    test('never shows again after Rate on Play Store', () async {
      int count = 10;
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => count,
        openStoreHandler: () async => true,
      );

      await service.markRated(stars: 5);
      expect(await service.shouldShowPrompt(), isFalse);

      count = 100;
      expect(await service.shouldShowPrompt(), isFalse);
    });
  });

  group('DatabaseHelper.getTotalExpenseCount', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    test('counts entries across multiple active and archived books', () async {
      final dbHelper = DatabaseHelper.instance;
      const scope = 'test_review_count_scope';
      final db = await dbHelper.database;
      await db.delete('expenses', where: 'owner_scope = ?', whereArgs: [scope]);
      await db.delete('books', where: 'owner_scope = ?', whereArgs: [scope]);

      final now = DateTime(2026, 1, 1).toIso8601String();
      final book1Id = await db.insert('books', {
        'name': 'Book One',
        'archived': 0,
        'owner_scope': scope,
        'created_at': now,
        'updated_at': now,
      });
      final book2Id = await db.insert('books', {
        'name': 'Book Two',
        'archived': 0,
        'owner_scope': scope,
        'created_at': now,
        'updated_at': now,
      });
      final archivedBookId = await db.insert('books', {
        'name': 'Archived Book',
        'archived': 1,
        'owner_scope': scope,
        'created_at': now,
        'updated_at': now,
      });

      for (int i = 0; i < 4; i++) {
        await db.insert('expenses', {
          'description': 'B1-$i',
          'amount': 10.0,
          'amount_minor': 1000,
          'credit': 0,
          'date': DateTime(2026, 1, 1 + i).toIso8601String(),
          'book_id': book1Id,
          'owner_scope': scope,
          'created_at': now,
          'updated_at': now,
        });
      }
      for (int i = 0; i < 4; i++) {
        await db.insert('expenses', {
          'description': 'B2-$i',
          'amount': 20.0,
          'amount_minor': 2000,
          'credit': 0,
          'date': DateTime(2026, 1, 10 + i).toIso8601String(),
          'book_id': book2Id,
          'owner_scope': scope,
          'created_at': now,
          'updated_at': now,
        });
      }
      for (int i = 0; i < 2; i++) {
        await db.insert('expenses', {
          'description': 'Arch-$i',
          'amount': 5.0,
          'amount_minor': 500,
          'credit': 0,
          'date': DateTime(2026, 1, 20 + i).toIso8601String(),
          'book_id': archivedBookId,
          'owner_scope': scope,
          'created_at': now,
          'updated_at': now,
        });
      }

      final total = await dbHelper.getTotalExpenseCount(ownerScope: scope);
      expect(total, 10);
    });
  });
}
