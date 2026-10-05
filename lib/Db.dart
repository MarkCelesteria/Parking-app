import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class Visit {
  final int id;
  final String plate;
  final String day;
  final int status; // 0 = unpaid, 1 = paid

  const Visit({
    required this.id,
    required this.plate,
    required this.day,
    required this.status,
  });

  bool get paid => status == 1;

  Visit asPaid() => Visit(id: id, plate: plate, day: day, status: 1);

  factory Visit.fromMap(Map<String, Object?> m) => Visit(
        id: m['id'] as int,
        plate: m['plate'] as String,
        day: m['day'] as String,
        status: m['status'] as int,
      );
}

class ScanOutcome {
  final Visit visit;
  final bool isNew; // true if this scan just created the record
  const ScanOutcome(this.visit, {required this.isNew});
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  Database? _db;

  Future<Database> get _database async => _db ??= await _open();

  Future<Database> _open() async {
    final path = p.join(await getDatabasesPath(), 'parking.db');
    return openDatabase(
      path,
      version: 1,
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE visits (
            id         INTEGER PRIMARY KEY AUTOINCREMENT,
            plate      TEXT NOT NULL,
            day        TEXT NOT NULL,
            status     INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            synced     INTEGER NOT NULL DEFAULT 0,
            UNIQUE(plate, day)
          )
        ''');
        await d.execute('CREATE INDEX idx_visits_day ON visits(day)');
      },
    );
  }

  String today() {
    final n = DateTime.now();
    final m = n.month.toString().padLeft(2, '0');
    final d = n.day.toString().padLeft(2, '0');
    return '${n.year}-$m-$d';
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Core flow: plate exists today -> return it; otherwise add as unpaid.
  Future<ScanOutcome> scan(String plate) async {
    final d = await _database;
    final day = today();
    final rows = await d.query(
      'visits',
      where: 'plate = ? AND day = ?',
      whereArgs: [plate, day],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      return ScanOutcome(Visit.fromMap(rows.first), isNew: false);
    }
    final id = await d.insert('visits', {
      'plate': plate,
      'day': day,
      'status': 0,
      'updated_at': _now(),
      'synced': 0,
    });
    return ScanOutcome(
      Visit(id: id, plate: plate, day: day, status: 0),
      isNew: true,
    );
  }

  Future<void> markPaid(int id) async {
    final d = await _database;
    await d.update(
      'visits',
      {'status': 1, 'updated_at': _now(), 'synced': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Visit>> todayList() async {
    final d = await _database;
    final rows = await d.query(
      'visits',
      where: 'day = ?',
      whereArgs: [today()],
      orderBy: 'id DESC',
    );
    return rows.map(Visit.fromMap).toList();
  }
}