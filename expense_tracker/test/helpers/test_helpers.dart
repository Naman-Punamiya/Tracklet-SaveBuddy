import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void setupTestDatabase() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  DatabaseHelper.testDatabasePath = inMemoryDatabasePath;
  DatabaseHelper.allowUninitializedWritesForTesting = true;
  ConnectivityService.mockStatus = ConnectivityStatus.offline;
  ConnectivityService.mockStreamController = null;
  GoogleFonts.config.allowRuntimeFetching = false;
  setupTestSecureStorage();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('com.llfbandit.app_links/messages'),
    (MethodCall methodCall) async => null,
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('com.llfbandit.app_links/events'),
    (MethodCall methodCall) async => null,
  );
}

void setupTestSecureStorage([Map<String, String>? initialValues]) {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(initialValues ?? {});
}

Future<void> resetTestDatabase() async {
  DatabaseHelper.testMigrationIdentityContext = null;
  DatabaseHelper.resetDatabase();
  AuthSessionService.instance.resetForTesting();
  final db = await DatabaseHelper.instance.database;
  await db.delete('expenses');
  await db.delete('books');
  await db.delete('categories');
  await db.delete('investments');
  await db.delete('pending_sync');
  await db.delete('app_meta');
}

void setupTestSharedPreferences({Map<String, Object> initialValues = const {}}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(initialValues);
  setupTestSecureStorage();
}
