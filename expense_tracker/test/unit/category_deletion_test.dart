import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.testDatabasePath = inMemoryDatabasePath;
    DatabaseHelper.allowUninitializedWritesForTesting = true;
  });

  setUp(() async {
    DatabaseHelper.resetDatabase();
    final db = await DatabaseHelper.instance.database;
    await db.delete('expenses');
    await db.delete('books');
    await db.delete('categories');
    await db.delete('pending_sync');
  });

  test('Test 1: Adding a category locally creates valid record', () async {
    final repo = CategoryRepository();
    await repo.addCategory('Test Category', 'Shopping', 'basicAuth');

    final list = await repo.getCategories();
    expect(list.any((c) => c['name'] == 'Test Category'), isTrue);
  });

  test('Test 2: Deleting a category without expenses succeeds', () async {
    final repo = CategoryRepository();
    await repo.addCategory('To Delete', 'Food', 'basicAuth');
    var list = await repo.getCategories();
    final cat = list.firstWhere((c) => c['name'] == 'To Delete');

    await repo.deleteCategory(cat['id'].toString(), 'basicAuth');

    list = await repo.getCategories();
    expect(list.any((c) => c['name'] == 'To Delete'), isFalse);
  });

  test('Test 3: Deleting a category with associated expense', () async {
    final repo = CategoryRepository();
    await repo.addCategory('Linked Category', 'Food', 'basicAuth');
    final list = await repo.getCategories();
    final cat = list.firstWhere((c) => c['name'] == 'Linked Category');

    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    final bookId = await db.insert('books', {
      'name': 'Test Book',
      'created_at': now,
      'updated_at': now,
      'synced': 1,
    });

    await db.insert('expenses', {
      'description': 'Lunch',
      'amount': 250.0,
      'credit': 0,
      'date': now,
      'book_id': bookId,
      'category_id': cat['id'],
      'created_at': now,
      'updated_at': now,
      'synced': 1,
    });

    // Now delete the category
    await repo.deleteCategory(cat['id'].toString(), 'basicAuth');

    final updatedCategories = await repo.getCategories();
    expect(updatedCategories.any((c) => c['name'] == 'Linked Category'), isFalse);

    // Check expense
    final expenses = await DatabaseHelper.instance.getLocalExpensesByBook(bookId);
    expect(expenses.length, 1);
    expect(expenses.first['category'], isNull);
  });

  test('Test 4: Deleting a category by serverId when localId differs', () async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    final localId = await db.insert('categories', {
      'server_id': 999,
      'name': 'Server Cat',
      'icon': 'Food',
      'color': '#000000',
      'created_at': now,
      'updated_at': now,
      'synced': 1,
    });

    final repo = CategoryRepository();
    // Try deleting using server_id '999' instead of localId
    await repo.deleteCategory('999', 'basicAuth');

    final cat = await DatabaseHelper.instance.getLocalCategoryById(localId);
    expect(cat, isNull);
  });

  test('Test 5: AppDataEvents is emitted when category is added, updated, or deleted', () async {
    final events = <DataChangeEvent>[];
    final sub = AppDataEvents.stream.listen((e) => events.add(e.type));

    final repo = CategoryRepository();
    await repo.addCategory('Event Cat', 'Food', 'basicAuth');
    final list = await repo.getCategories();
    final cat = list.firstWhere((c) => c['name'] == 'Event Cat');

    await repo.updateCategory(cat['id'].toString(), 'Event Cat Updated', 'Food', 'basicAuth');
    await repo.deleteCategory(cat['id'].toString(), 'basicAuth');

    await Future.delayed(const Duration(milliseconds: 50));
    await sub.cancel();

    expect(events, contains(DataChangeEvent.categoryAdded));
    expect(events, contains(DataChangeEvent.categoryUpdated));
    expect(events, contains(DataChangeEvent.categoryDeleted));
  });
}
