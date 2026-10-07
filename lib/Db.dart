import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'plate.dart';
import 'profile.dart';

class Visit {
  final int id;
  final String plate;
  final String day;
  final int scanAt;
  final int? paidAt;
  final int paidUntil; // paid while this is in the future
  final double amount;
  final String? color;
  final String vtype; // car, motorcycle, tricycle, truck

  const Visit({
    required this.id,
    required this.plate,
    required this.day,
    required this.scanAt,
    this.paidAt,
    this.paidUntil = 0,
    this.amount = 0,
    this.color,
    this.vtype = 'car',
  });

  bool get paid => paidUntil > DateTime.now().millisecondsSinceEpoch;

  Visit copyWith({
    int? paidAt,
    int? paidUntil,
    double? amount,
    String? color,
    String? vtype,
  }) =>
      Visit(
        id: id,
        plate: plate,
        day: day,
        scanAt: scanAt,
        paidAt: paidAt ?? this.paidAt,
        paidUntil: paidUntil ?? this.paidUntil,
        amount: amount ?? this.amount,
        color: color ?? this.color,
        vtype: vtype ?? this.vtype,
      );

  factory Visit.fromMap(Map<String, Object?> m) => Visit(
        id: m['id'] as int,
        plate: m['plate'] as String,
        day: m['day'] as String,
        scanAt: m['scan_at'] as int,
        paidAt: m['paid_at'] as int?,
        paidUntil: m['paid_until'] as int,
        amount: (m['amount'] as num).toDouble(),
        color: m['color'] as String?,
        vtype: (m['vtype'] as String?) ?? 'car',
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

  Profile _profile = Profile.join();
  Database? _db;

  Profile get profile => _profile;

  Future<Database> get _database async => _db ??= await _open();

  /// Switch to a profile's own database file.
  Future<void> use(Profile pr) async {
    if (_db != null && _profile.slot != pr.slot) {
      await _db!.close();
      _db = null;
    }
    _profile = pr;
  }

  /// Erase all data of a profile slot.
  Future<void> wipe(int slot) async {
    if (_profile.slot == slot) {
      await _db?.close();
      _db = null;
    }
    await deleteDatabase(p.join(await getDatabasesPath(), 'parking_$slot.db'));
  }

  Future<Database> _open() async {
    final path = p.join(await getDatabasesPath(), _profile.dbName);
    return openDatabase(
      path,
      version: 2,
      onUpgrade: (d, oldV, newV) async {
        if (oldV < 2) {
          await d.execute('ALTER TABLE visits ADD COLUMN vtype TEXT');
        }
      },
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE visits (
            id          INTEGER PRIMARY KEY AUTOINCREMENT,
            plate       TEXT NOT NULL,
            day         TEXT NOT NULL,
            scan_at     INTEGER NOT NULL,
            paid_at     INTEGER,
            paid_until  INTEGER NOT NULL DEFAULT 0,
            amount      REAL NOT NULL DEFAULT 0,
            color       TEXT,
            vtype       TEXT,
            updated_at  INTEGER NOT NULL,
            synced      INTEGER NOT NULL DEFAULT 0,
            UNIQUE(plate, day)
          )
        ''');
        await d.execute('CREATE INDEX idx_visits_day ON visits(day)');
        await d.execute('''
          CREATE TABLE subs (
            plate      TEXT PRIMARY KEY,
            until      INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            synced     INTEGER NOT NULL DEFAULT 0
          )
        ''');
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

  String _qs(int n) => List.filled(n, '?').join(',');

  /// Plate exists today -> return it; otherwise add it. A new visit copies the
  /// vehicle's last known color/type, and is covered if subscribed.
  Future<ScanOutcome> scan(String plate) async {
    final d = await _database;
    final day = today();
    final alts = lookalikes(plate);
    final rows = await d.query(
      'visits',
      where: 'plate IN (${_qs(alts.length)}) AND day = ?',
      whereArgs: [...alts, day],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      return ScanOutcome(Visit.fromMap(rows.first), isNew: false);
    }
    final now = _now();
    var until = 0;
    if (_profile.isExempt(plate)) {
      final n = DateTime.now();
      until = DateTime(n.year, n.month, n.day + 1).millisecondsSinceEpoch;
    }
    if (_profile.mode == PayMode.subscription) {
      final s = await d.query(
        'subs',
        where: 'plate IN (${_qs(alts.length)})',
        whereArgs: alts,
        orderBy: 'until DESC',
        limit: 1,
      );
      if (s.isNotEmpty && (s.first['until'] as int) > now) {
        until = s.first['until'] as int;
      }
    }
    final cr = await d.query(
      'visits',
      columns: ['color'],
      where: 'plate IN (${_qs(alts.length)}) AND color IS NOT NULL',
      whereArgs: alts,
      orderBy: 'id DESC',
      limit: 1,
    );
    final lastColor = cr.isEmpty ? null : cr.first['color'] as String?;
    final vr = await d.query(
      'visits',
      columns: ['vtype'],
      where: 'plate IN (${_qs(alts.length)}) AND vtype IS NOT NULL',
      whereArgs: alts,
      orderBy: 'id DESC',
      limit: 1,
    );
    final vtype =
        vr.isEmpty ? vehicleTypeOf(plate) : vr.first['vtype'] as String;
    final id = await d.insert('visits', {
      'color': lastColor,
      'vtype': vtype,
      'plate': plate,
      'day': day,
      'scan_at': now,
      'paid_until': until,
      'updated_at': now,
      'synced': 0,
    });
    return ScanOutcome(
      Visit(
        id: id,
        plate: plate,
        day: day,
        scanAt: now,
        paidUntil: until,
        color: lastColor,
        vtype: vtype,
      ),
      isNew: true,
    );
  }

  /// Take a payment according to the profile's mode and the vehicle's price.
  Future<Visit> pay(Visit v) async {
    final d = await _database;
    final now = _now();
    final pr = _profile;
    var until = 0;
    switch (pr.mode) {
      case PayMode.day:
        final s = v.day.split('-').map(int.parse).toList();
        until = DateTime(s[0], s[1], s[2] + 1).millisecondsSinceEpoch;
        break;
      case PayMode.hours:
        final base = v.paidUntil > now ? v.paidUntil : now;
        until = base + pr.n * 3600000;
        break;
      case PayMode.subscription:
        final r = await d.query('subs',
            where: 'plate = ?', whereArgs: [v.plate], limit: 1);
        final cur = r.isEmpty ? 0 : r.first['until'] as int;
        until = (cur > now ? cur : now) + pr.n * 86400000;
        await d.insert(
          'subs',
          {'plate': v.plate, 'until': until, 'updated_at': now, 'synced': 0},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        break;
    }
    final amount = v.amount + pr.priceFor(v.vtype);
    await d.update(
      'visits',
      {
        'paid_at': now,
        'paid_until': until,
        'amount': amount,
        'updated_at': now,
        'synced': 0,
      },
      where: 'id = ?',
      whereArgs: [v.id],
    );
    return v.copyWith(paidAt: now, paidUntil: until, amount: amount);
  }

  Future<Visit> setVtype(Visit v, String t) async {
    final d = await _database;
    await d.update(
      'visits',
      {'vtype': t, 'updated_at': _now(), 'synced': 0},
      where: 'id = ?',
      whereArgs: [v.id],
    );
    return v.copyWith(vtype: t);
  }

  Future<Visit> setColor(Visit v, String color) async {
    final d = await _database;
    await d.update(
      'visits',
      {'color': color, 'updated_at': _now(), 'synced': 0},
      where: 'id = ?',
      whereArgs: [v.id],
    );
    return v.copyWith(color: color);
  }

  /// Fix a misread plate. Merges into an existing same-day record if one exists.
  Future<Visit> updatePlate(Visit v, String newPlate) async {
    final d = await _database;
    if (newPlate == v.plate) return v;
    return d.transaction<Visit>((t) async {
      await t.update('subs', {'plate': newPlate},
          where: 'plate = ?',
          whereArgs: [v.plate],
          conflictAlgorithm: ConflictAlgorithm.ignore);
      final rows = await t.query(
        'visits',
        where: 'plate = ? AND day = ? AND id != ?',
        whereArgs: [newPlate, v.day, v.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        await t.update(
          'visits',
          {'plate': newPlate, 'updated_at': _now(), 'synced': 0},
          where: 'id = ?',
          whereArgs: [v.id],
        );
        return Visit(
          id: v.id,
          plate: newPlate,
          day: v.day,
          scanAt: v.scanAt,
          paidAt: v.paidAt,
          paidUntil: v.paidUntil,
          amount: v.amount,
          color: v.color,
          vtype: v.vtype,
        );
      }
      final o = Visit.fromMap(rows.first);
      final m = Visit(
        id: o.id,
        plate: o.plate,
        day: o.day,
        scanAt: o.scanAt < v.scanAt ? o.scanAt : v.scanAt,
        paidAt: (o.paidAt ?? 0) >= (v.paidAt ?? 0) ? o.paidAt : v.paidAt,
        paidUntil: o.paidUntil > v.paidUntil ? o.paidUntil : v.paidUntil,
        amount: o.amount + v.amount,
        color: o.color ?? v.color,
        vtype: o.vtype,
      );
      await t.update(
        'visits',
        {
          'scan_at': m.scanAt,
          'paid_at': m.paidAt,
          'paid_until': m.paidUntil,
          'amount': m.amount,
          'color': m.color,
          'updated_at': _now(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [o.id],
      );
      await t.delete('visits', where: 'id = ?', whereArgs: [v.id]);
      return m;
    });
  }

  Future<void> deleteVisit(int id) async {
    final d = await _database;
    await d.delete('visits', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Visit>> allVisits({String q = ''}) async {
    final d = await _database;
    final rows = await d.query(
      'visits',
      where: q.isEmpty ? null : 'plate LIKE ?',
      whereArgs: q.isEmpty ? null : ['%$q%'],
      orderBy: 'day DESC, id DESC',
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<Visit>> unpaidBefore(Visit v) async {
    final d = await _database;
    final alts = lookalikes(v.plate);
    final rows = await d.query(
      'visits',
      where: 'plate IN (${_qs(alts.length)}) AND day < ? AND paid_until = 0',
      whereArgs: [...alts, v.day],
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<Visit>> allUnpaid({String q = ''}) async {
    final d = await _database;
    final rows = await d.query(
      'visits',
      where:
          '(paid_until = 0 OR (day = ? AND paid_until <= ?))${q.isEmpty ? '' : ' AND plate LIKE ?'}',
      whereArgs: [today(), _now(), if (q.isNotEmpty) '%$q%'],
      orderBy: 'day DESC, id DESC',
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<Map<String, Object?>>> monthTotals() async {
    final d = await _database;
    return d.rawQuery(
        'SELECT substr(day,1,7) AS m, SUM(amount) AS s, COUNT(DISTINCT day) AS n FROM visits GROUP BY m ORDER BY m DESC');
  }

  Future<List<Visit>> visitsInMonth(String ym) async {
    final d = await _database;
    final rows = await d.query('visits',
        where: 'day LIKE ?', whereArgs: ['$ym-%'], orderBy: 'day, id');
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<String>> daysWithData() async {
    final d = await _database;
    final r = await d.rawQuery('SELECT DISTINCT day FROM visits');
    return r.map((e) => e['day'] as String).toList();
  }

  Future<List<Visit>> visitsOn(String day, {String q = ''}) async {
    final d = await _database;
    final rows = await d.query(
      'visits',
      where: q.isEmpty ? 'day = ?' : 'day = ? AND plate LIKE ?',
      whereArgs: q.isEmpty ? [day] : [day, '%$q%'],
      orderBy: 'id DESC',
    );
    return rows.map(Visit.fromMap).toList();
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