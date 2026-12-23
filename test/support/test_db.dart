import 'package:sqlite3/sqlite3.dart';
import 'package:zynk/core/config/powersync.dart' show schema;

/// An in-memory database with the same tables and columns as the app's local
/// one, so queries run against real SQLite.
Database openTestDb() {
  final db = sqlite3.openInMemory();
  for (final table in schema.tables) {
    final columns = [
      'id TEXT',
      for (final c in table.columns) '"${c.name}" ${c.type.sqlite}',
    ];
    db.execute('CREATE TABLE ${table.name} (${columns.join(', ')})');
  }
  return db;
}

void insert(Database db, String table, Map<String, Object?> row) => db.execute(
  'INSERT INTO $table (${row.keys.join(', ')}) '
  'VALUES (${List.filled(row.length, '?').join(', ')})',
  row.values.toList(),
);
