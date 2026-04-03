import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../models/measurement_model.dart';

/// SQLite database for persisting measurement history.
class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'cardamom_history.db');

    return openDatabase(
      path,
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            image_path TEXT NOT NULL,
            annotated_image_path TEXT,
            timestamp TEXT NOT NULL,
            coin_radius_px REAL NOT NULL,
            scale_mm_per_px REAL NOT NULL,
            pod_count INTEGER NOT NULL,
            mean_diameter_mm REAL NOT NULL,
            max_diameter_mm REAL NOT NULL,
            min_diameter_mm REAL NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE pods (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            feret_diameter_mm REAL NOT NULL,
            width_mm REAL NOT NULL,
            height_mm REAL NOT NULL,
            FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE sessions ADD COLUMN annotated_image_path TEXT');
        }
      },
    );
  }

  /// Insert a full measurement session and all its pods. Returns new session id.
  Future<int> insertSession(MeasurementSession session) async {
    final db = await database;
    return db.transaction((txn) async {
      final sessionId = await txn.insert('sessions', session.toMap());
      for (final pod in session.pods) {
        await txn.insert('pods', {
          'session_id': sessionId,
          ...pod.toMap(),
        });
      }
      return sessionId;
    });
  }

  /// Load all sessions (most recent first), with their pods.
  Future<List<MeasurementSession>> getAllSessions() async {
    final db = await database;
    final rows = await db.query('sessions', orderBy: 'id DESC');
    final sessions = <MeasurementSession>[];
    for (final row in rows) {
      final id = row['id'] as int;
      final podRows = await db.query('pods',
          where: 'session_id = ?', whereArgs: [id]);
      final pods = podRows
          .map((r) => PodMeasurement(
                feretDiameterMm: (r['feret_diameter_mm'] as num).toDouble(),
                widthMm: (r['width_mm'] as num).toDouble(),
                heightMm: (r['height_mm'] as num).toDouble(),
              ))
          .toList();
      sessions.add(MeasurementSession.fromMap(row, pods));
    }
    return sessions;
  }

  /// Delete a session by id (cascades to pods).
  Future<void> deleteSession(int id) async {
    final db = await database;
    await db.delete('sessions', where: 'id = ?', whereArgs: [id]);
  }
}
