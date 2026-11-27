import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Represents a queued write operation recorded while offline.
class OfflineMutation {
  final int? id;
  final String type; // 'workout' | 'meal' | 'water' | 'pain' | 'survey' | 'vitals' | 'vision'
  final Map<String, dynamic> payload;
  final int timestamp;
  final int retryCount;

  const OfflineMutation({
    this.id,
    required this.type,
    required this.payload,
    required this.timestamp,
    this.retryCount = 0,
  });

  factory OfflineMutation.fromMap(Map<String, dynamic> row) => OfflineMutation(
        id: row['id'] as int?,
        type: row['type'] as String,
        payload: jsonDecode(row['payload_json'] as String) as Map<String, dynamic>,
        timestamp: row['timestamp'] as int,
        retryCount: (row['retry_count'] as int?) ?? 0,
      );
}

/// Native SQLite cache and offline mutation queue replacing browser IndexedDB.
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String _dbName = 'physiotwin_mobile.db';
  static const int _dbVersion = 1;

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);
    _db = await openDatabase(
      path,
      version: _dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE offline_cache (
            key TEXT PRIMARY KEY,
            data_json TEXT NOT NULL,
            timestamp INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE mutation_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            retry_count INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE local_vitals (
            id TEXT PRIMARY KEY,
            user_id TEXT NOT NULL,
            type TEXT NOT NULL,
            value REAL NOT NULL,
            unit TEXT NOT NULL,
            timestamp TEXT NOT NULL,
            source TEXT NOT NULL,
            note TEXT,
            extra_json TEXT
          )
        ''');
      },
    );
    return _db!;
  }

  Future<void> setCache(String key, dynamic data) async {
    final db = await database;
    await db.insert(
      'offline_cache',
      {
        'key': key,
        'data_json': jsonEncode(data),
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<T?> getCache<T>(String key) async {
    final db = await database;
    final rows = await db.query(
      'offline_cache',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      return jsonDecode(rows.first['data_json'] as String) as T;
    } catch (_) {
      return null;
    }
  }

  Future<int> enqueueMutation(String type, Map<String, dynamic> payload) async {
    final db = await database;
    return db.insert('mutation_queue', {
      'type': type,
      'payload_json': jsonEncode(payload),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'retry_count': 0,
    });
  }

  Future<List<OfflineMutation>> getPendingMutations() async {
    final db = await database;
    final rows = await db.query('mutation_queue', orderBy: 'timestamp ASC');
    return rows.map(OfflineMutation.fromMap).toList();
  }

  Future<int> getPendingCount() async {
    final db = await database;
    final res = await db.rawQuery('SELECT COUNT(*) AS cnt FROM mutation_queue');
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<void> deleteMutation(int id) async {
    final db = await database;
    await db.delete('mutation_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> incrementRetry(int id) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE mutation_queue SET retry_count = retry_count + 1 WHERE id = ?',
      [id],
    );
  }

  Future<void> saveLocalVital({
    required String id,
    required String userId,
    required String type,
    required double value,
    required String unit,
    required String timestamp,
    required String source,
    String? note,
    Map<String, dynamic>? extra,
  }) async {
    final db = await database;
    await db.insert(
      'local_vitals',
      {
        'id': id,
        'user_id': userId,
        'type': type,
        'value': value,
        'unit': unit,
        'timestamp': timestamp,
        'source': source,
        'note': note,
        'extra_json': extra != null ? jsonEncode(extra) : null,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getLocalVitals(String userId, {int limit = 100}) async {
    final db = await database;
    return db.query(
      'local_vitals',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'timestamp DESC',
      limit: limit,
    );
  }
}
