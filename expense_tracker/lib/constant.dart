const String baseUrl = String.fromEnvironment(
  'BASE_URL',
  defaultValue: 'https://132.226.191.34',
);

String expenseUrl = "$baseUrl/expenses/";
String bookUrl = "$baseUrl/books/";
String categoryUrl = "$baseUrl/categories/";
String investmentUrl = "$baseUrl/investments/";
String userUrl = "$baseUrl/api/users/";
String syncMigrateUrl = "$baseUrl/api/sync/migrate";