import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'plate.dart';
import 'profile.dart';
import 'settings.dart';

import 'dart:typed_data';

DateTime _addMonths(DateTime b, int n) {
  final y = b.year + (b.month - 1 + n) ~/ 12;
  final m = (b.month - 1 + n) % 12 + 1;
  final last = DateTime(y, m + 1, 0).day;
  return b.day > last ? DateTime(y, m + 1, 1) : DateTime(y, m, b.day);
}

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
  final double due; // price owed for this visit, locked when it was scanned
  final int owed; // OTHER unpaid visits of this vehicle
  final double owedAmt; // money owed for those, at the prices of their days
  final bool own; // created on THIS device (a Join may delete only these)
  final int section; // price section it was scanned in (0 = none)
  final String? subName; // name of the subscription covering this visit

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
    this.due = 0,
    this.owed = 0,
    this.owedAmt = 0,
    this.own = false,
    this.section = 0,
    this.subName,
  });

  bool get paid => paidUntil > DateTime.now().millisecondsSinceEpoch;

  Visit copyWith({
    int? paidAt,
    int? paidUntil,
    double? amount,
    String? color,
    String? vtype,
    double? due,
    int? owed,
    double? owedAmt,
  }) => Visit(
    id: id,
    plate: plate,
    day: day,
    scanAt: scanAt,
    paidAt: paidAt ?? this.paidAt,
    paidUntil: paidUntil ?? this.paidUntil,
    amount: amount ?? this.amount,
    color: color ?? this.color,
    vtype: vtype ?? this.vtype,
    due: due ?? this.due,
    owed: owed ?? this.owed,
    owedAmt: owedAmt ?? this.owedAmt,
    own: own,
    section: section,
    subName: subName,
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
    due: ((m['due'] as num?) ?? 0).toDouble(),
    owed: (m['owed'] as int?) ?? 0,
    owedAmt: ((m['owed_amt'] as num?) ?? 0).toDouble(),
    own: m['own'] == 1,
    section: (m['section'] as int?) ?? 0,
    subName: m['sub_name'] as String?,
  );
}

class ScanOutcome {
  final Visit visit;
  final bool isNew; // true if this scan just created the record
  final bool newVehicle;
  const ScanOutcome(this.visit, {required this.isNew, this.newVehicle = false});
}

class TodaySummary {
  final List<Visit> recent;
  final int count, cars, motorcycles, paid;
  final double amount;
  const TodaySummary({
    this.recent = const [],
    this.count = 0,
    this.cars = 0,
    this.motorcycles = 0,
    this.paid = 0,
    this.amount = 0,
  });
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  Profile _profile = Profile.join();
  Database? _db;

  Profile get profile => _profile;

  Future<Database> get _database async => _db ??= await _open();

  // vehicles = one row per plate (type, color, last scan, unpaid count + money).
  // visits = one row per day; "due" = price owed if still unpaid (locked at scan).
  static const _vehiclesSql = '''
    CREATE TABLE vehicles (
      id          INTEGER PRIMARY KEY AUTOINCREMENT,
      plate       TEXT NOT NULL UNIQUE,
      vtype       TEXT,
      color       TEXT,
      last_scan   INTEGER NOT NULL DEFAULT 0,
      owed_n      INTEGER NOT NULL DEFAULT 0,
      owed_amt    REAL NOT NULL DEFAULT 0,
      advance     REAL NOT NULL DEFAULT 0,
      updated_at  INTEGER NOT NULL DEFAULT 0,
      synced      INTEGER NOT NULL DEFAULT 0
    )
  ''';

  static String _visitsSql(String name) =>
      '''
    CREATE TABLE $name (
      id          INTEGER PRIMARY KEY AUTOINCREMENT,
      vehicle_id  INTEGER NOT NULL,
      day         TEXT NOT NULL,
      scan_at     INTEGER NOT NULL,
      paid_at     INTEGER,
      paid_until  INTEGER NOT NULL DEFAULT 0,
      amount      REAL NOT NULL DEFAULT 0,
      due         REAL NOT NULL DEFAULT 0,
      own         INTEGER NOT NULL DEFAULT 0,
      updated_at  INTEGER NOT NULL,
      synced      INTEGER NOT NULL DEFAULT 0,
      section     INTEGER NOT NULL DEFAULT 0
    )
  ''';

  // Visit rows joined with their vehicle. owed / owed_amt = the vehicle's
  // unpaid totals minus this visit itself.
  static const _sel =
      'SELECT v.id, ve.plate, v.day, v.scan_at, v.paid_at, v.paid_until, '
      'v.amount, v.due, v.own, v.section, ve.color, ve.vtype, '
      'MAX(0, ve.owed_n - (CASE WHEN v.paid_until = 0 THEN 1 ELSE 0 END)) AS owed, '
      'MAX(0, ve.owed_amt - (CASE WHEN v.paid_until = 0 THEN v.due ELSE 0 END)) AS owed_amt, '
      '(SELECT s.name FROM subs s WHERE s.plate = ve.plate) AS sub_name '
      'FROM visits v JOIN vehicles ve ON ve.id = v.vehicle_id';

  /// owed_n += dn, owed_amt += da (never below 0).
  Future<void> _owe(DatabaseExecutor t, int vid, int dn, double da) async {
    await t.rawUpdate(
      'UPDATE vehicles SET owed_n = MAX(0, owed_n + ?), owed_amt = MAX(0, owed_amt + ?) WHERE id = ?',
      [dn, da, vid],
    );
  }

  /// Switch to a profile's own database file.
  Future<void> use(Profile pr) async {
    if (_db != null && _profile.slot != pr.slot) {
      await _db!.close();
      _db = null;
    }
    _profile = pr;
    await _cleanup();
  }

  /// Once per calendar month (first open of a new month): delete data older
  /// than the profile's keep window. Example: keep 1 month, on Dec 1 everything
  /// before Nov 1 goes. The first run only stamps the month (deletes nothing).
  Future<void> _cleanup() async {
    final sp = await SharedPreferences.getInstance();
    final key = 'clean_${_profile.slot}';
    final ym = today().substring(0, 7);
    final last = sp.getString(key);
    if (last == ym) return;
    if (last != null) {
      final n = DateTime.now();
      final cut = DateTime(n.year, n.month - _profile.keepMonths, 1);
      final cutDay = '${cut.year}-${cut.month.toString().padLeft(2, '0')}-01';
      final cutMs = cut.millisecondsSinceEpoch;
      final d = await _database;
      await d.transaction((t) async {
        await t.delete('visits', where: 'day < ?', whereArgs: [cutDay]);
        await t.delete('photos', where: 'visit NOT IN (SELECT id FROM visits)');
        await t.delete('activity', where: 'at < ?', whereArgs: [cutMs]);
        await t.delete(
          'ledger',
          where: 'at < ? AND at < COALESCE((SELECT MIN(start) FROM shifts WHERE end IS NULL),?)',
          whereArgs: [cutMs, cutMs],
        );
        await t.delete('shifts', where: 'end < ?', whereArgs: [cutMs]);
        await t.delete(
          'vehicles',
          where: 'last_scan < ? AND advance = 0',
          whereArgs: [cutMs],
        );
        await t.delete('subs', where: 'until < ?', whereArgs: [cutMs]);
        await t.delete('sub_sales', where: 'day < ?', whereArgs: [cutDay]);
        await t.delete('adv_sales', where: 'day < ?', whereArgs: [cutDay]);
        await t.delete('extra_sales', where: 'day < ?', whereArgs: [cutDay]);
      });
    }
    await sp.setString(key, ym);
  }

  /// Backup: closes this slot's open DB (so it is flushed), returns the file.
  Future<List<int>?> dbBytes(int slot) async {
    if (_profile.slot == slot) {
      await _db?.close();
      _db = null;
    }
    final f = File(p.join(await getDatabasesPath(), 'parking_$slot.db'));
    return await f.exists() ? await f.readAsBytes() : null;
  }

  /// Restore: replaces the DB file of a slot.
  Future<void> restoreDb(int slot, List<int> bytes) async {
    if (_profile.slot == slot) {
      await _db?.close();
      _db = null;
    }
    final path = p.join(await getDatabasesPath(), 'parking_$slot.db');
    for (final x in ['-journal', '-wal', '-shm']) {
      final f = File('$path$x');
      if (await f.exists()) await f.delete();
    }
    await File(path).writeAsBytes(bytes, flush: true);
  }

  /// Delete all visits of a slot. Vehicles, subscriptions, advance balances and
  /// sales stay; the unpaid counters are zeroed because they come from visits.
  Future<void> resetVisits(int slot) async {
    final path = p.join(await getDatabasesPath(), 'parking_$slot.db');
    if (!await File(path).exists()) return;
    final own = _profile.slot == slot;
    final d = own ? await _database : await openDatabase(path);
    try {
      await d.transaction((t) async {
        await t.delete('visits');
        if (own) {
          await t.delete('photos');
          await t.delete('spaces');
        }
        await t.update('vehicles', {'owed_n': 0, 'owed_amt': 0});
      });
    } finally {
      if (!own) await d.close();
    }
  }

  /// Erase all data of a profile slot.
  Future<void> wipe(int slot) async {
    if (_profile.slot == slot) {
      await _db?.close();
      _db = null;
    }
    await deleteDatabase(p.join(await getDatabasesPath(), 'parking_$slot.db'));
  }

  /// One-time fill of due / owed_n / owed_amt for existing unpaid visits,
  /// using the profile's CURRENT prices (old prices aren't known).
  Future<void> _backfillOwed(Database d) async {
    final rows = await d.rawQuery(
      'SELECT v.id, ve.vtype FROM visits v JOIN vehicles ve ON ve.id = v.vehicle_id WHERE v.paid_until = 0',
    );
    for (final r in rows) {
      await d.update(
        'visits',
        {'due': _profile.priceFor((r['vtype'] as String?) ?? 'car')},
        where: 'id = ?',
        whereArgs: [r['id']],
      );
    }
    await d.execute('''
      UPDATE vehicles SET
        owed_n = (SELECT COUNT(*) FROM visits WHERE vehicle_id = vehicles.id AND paid_until = 0),
        owed_amt = (SELECT COALESCE(SUM(due), 0) FROM visits WHERE vehicle_id = vehicles.id AND paid_until = 0)
    ''');
  }

  static const _salesSql = '''
    CREATE TABLE IF NOT EXISTS sub_sales (
      id     INTEGER PRIMARY KEY AUTOINCREMENT,
      plate  TEXT NOT NULL,
      day    TEXT NOT NULL,
      months INTEGER NOT NULL,
      amount REAL NOT NULL
    )
  ''';

  static const _advSql = '''
    CREATE TABLE IF NOT EXISTS adv_sales (
      id     INTEGER PRIMARY KEY AUTOINCREMENT,
      plate  TEXT NOT NULL,
      day    TEXT NOT NULL,
      amount REAL NOT NULL
    )
  ''';

  static const _extraSql = '''
    CREATE TABLE IF NOT EXISTS extra_sales (
      id     INTEGER PRIMARY KEY AUTOINCREMENT,
      plate  TEXT NOT NULL,
      day    TEXT NOT NULL,
      vtype  TEXT NOT NULL,
      name   TEXT NOT NULL,
      amount REAL NOT NULL
    )
  ''';

  static const _notesSql = '''
    CREATE TABLE IF NOT EXISTS notes (
      id          INTEGER PRIMARY KEY AUTOINCREMENT,
      day         TEXT NOT NULL,
      text        TEXT NOT NULL,
      created_at  INTEGER NOT NULL,
      resolved_at INTEGER
    )
  ''';

  static const _dxSql = '''
    CREATE TABLE IF NOT EXISTS day_expenses (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      day        TEXT NOT NULL,
      name       TEXT NOT NULL,
      amount     REAL NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''';

  Future<Database> get store => _database;

  Future<void> audit(String detail, {String? actor}) async {
    if (!_profile.on('audit') || _profile.isJoin) return;
    final name = DevicePrefs.operatorName;
    await (await _database).insert('activity', {
      'at': _now(),
      'actor': actor ?? (name.isEmpty ? 'Host' : name),
      'detail': detail,
    });
  }

  Future<void> storePhoto(int visit, Uint8List jpeg) async {
    if (!_profile.isJoin && _profile.on('photo')) {
      await (await _database).insert('photos', {
        'visit': visit,
        'jpeg': jpeg,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<Database> _open() async {
    final path = p.join(await getDatabasesPath(), _profile.dbName);
    return openDatabase(
      path,
      version: 15,
      onOpen: (db) async {
        await db.execute(
          'CREATE TABLE IF NOT EXISTS reading_hints (raw TEXT PRIMARY KEY, corrected TEXT NOT NULL, at INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_visit_changes ON visits(updated_at)',
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_extra_visit ON extra_sales(plate, day)',
        );
        await db.execute(
          "CREATE TABLE IF NOT EXISTS spaces (space TEXT PRIMARY KEY, plate TEXT UNIQUE NOT NULL, state TEXT NOT NULL, at INTEGER NOT NULL)",
        );
        await db.execute(
          "CREATE TABLE IF NOT EXISTS photos (visit INTEGER PRIMARY KEY, jpeg BLOB NOT NULL)",
        );
        await db.execute(
          "CREATE TABLE IF NOT EXISTS activity (id INTEGER PRIMARY KEY, at INTEGER NOT NULL, actor TEXT NOT NULL, detail TEXT NOT NULL)",
        );
        await db.execute(
          "CREATE TABLE IF NOT EXISTS ledger (id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, visit INTEGER NOT NULL, plate TEXT NOT NULL, cents INTEGER NOT NULL, method TEXT NOT NULL, note TEXT NOT NULL, refund INTEGER UNIQUE)",
        );
        await db.execute(
          "CREATE TABLE IF NOT EXISTS shifts (id INTEGER PRIMARY KEY, start INTEGER NOT NULL, opening INTEGER NOT NULL, end INTEGER, counted INTEGER, expected INTEGER)",
        );
      },
      onUpgrade: (d, oldV, newV) async {
        if (oldV < 2) {
          await d.execute('ALTER TABLE visits ADD COLUMN vtype TEXT');
        }
        if (oldV < 3) {
          await d.execute(_vehiclesSql);
          await d.execute('''
            INSERT INTO vehicles(plate, vtype, color, last_scan, updated_at)
            SELECT plate,
              (SELECT x.vtype FROM visits x WHERE x.plate = v.plate AND x.vtype IS NOT NULL ORDER BY x.id DESC LIMIT 1),
              (SELECT x.color FROM visits x WHERE x.plate = v.plate AND x.color IS NOT NULL ORDER BY x.id DESC LIMIT 1),
              MAX(scan_at), MAX(updated_at)
            FROM visits v GROUP BY plate
          ''');
          await d.execute(_visitsSql('visits_new'));
          await d.execute('''
            INSERT INTO visits_new(id, vehicle_id, day, scan_at, paid_at, paid_until, amount, updated_at, synced)
            SELECT v.id, ve.id, v.day, v.scan_at, v.paid_at, v.paid_until, v.amount, v.updated_at, v.synced
            FROM visits v JOIN vehicles ve ON ve.plate = v.plate
          ''');
          await d.execute('DROP TABLE visits');
          await d.execute('ALTER TABLE visits_new RENAME TO visits');
          await d.execute('CREATE INDEX idx_visits_day ON visits(day)');
        } else if (oldV == 3) {
          await d.execute(
            'ALTER TABLE vehicles ADD COLUMN owed_n INTEGER NOT NULL DEFAULT 0',
          );
          await d.execute(
            'ALTER TABLE vehicles ADD COLUMN owed_amt REAL NOT NULL DEFAULT 0',
          );
          await d.execute(
            'ALTER TABLE visits ADD COLUMN due REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldV < 4) await _backfillOwed(d);
        if (oldV < 7) await d.execute(_salesSql);
        if (oldV < 8) await d.execute(_advSql);
        if (oldV < 10) {
          try {
            await d.execute(
              'ALTER TABLE visits ADD COLUMN section INTEGER NOT NULL DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldV < 9) await d.execute(_extraSql);
        if (oldV >= 3 && oldV < 6) {
          await d.execute(
            'ALTER TABLE vehicles ADD COLUMN advance REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldV >= 3 && oldV < 5) {
          await d.execute(
            'ALTER TABLE visits ADD COLUMN own INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldV < 11) {
          await d.execute(_visitsSql('visits_new'));
          await d.execute(
            'INSERT INTO visits_new(id, vehicle_id, day, scan_at, '
            'paid_at, paid_until, amount, due, own, updated_at, synced, section) '
            'SELECT id, vehicle_id, day, scan_at, paid_at, paid_until, amount, '
            'due, own, updated_at, synced, section FROM visits',
          );
          await d.execute('DROP TABLE visits');
          await d.execute('ALTER TABLE visits_new RENAME TO visits');
          await d.execute('CREATE INDEX idx_visits_day ON visits(day)');
          await d.execute(
            'CREATE INDEX idx_visits_vehicle ON visits(vehicle_id, day)',
          );
        }
        if (oldV < 12) {
          try {
            await d.execute('ALTER TABLE subs ADD COLUMN name TEXT');
          } catch (_) {}
        }
        if (oldV < 13) await d.execute(_notesSql);
        if (oldV < 14) await d.execute(_dxSql);
      },
      onCreate: (d, v) async {
        await d.execute(_vehiclesSql);
        await d.execute(_visitsSql('visits'));
        await d.execute(_salesSql);
        await d.execute(_advSql);
        await d.execute(_extraSql);
        await d.execute(_notesSql);
        await d.execute(_dxSql);
        await d.execute('CREATE INDEX idx_visits_day ON visits(day)');
        await d.execute('''
          CREATE TABLE subs (
            plate      TEXT PRIMARY KEY,
            until      INTEGER NOT NULL,
            name       TEXT,
            updated_at INTEGER NOT NULL,
            synced     INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await d.execute(
          'CREATE INDEX idx_visits_vehicle ON visits(vehicle_id, day)',
        );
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

  /// Plate has a visit today -> return it; otherwise add one. The vehicle row
  /// (type/color/owed) is reused if the plate is known, and is covered if subscribed.
  Future<void> _scanLock = Future.value();

  Future<ScanOutcome> scan(
    String plate, {
    bool exact = false,
    int section = 0,
  }) {
    final r = _scanLock.then(
      (_) => _scan(plate, exact: exact, section: section),
    );
    _scanLock = r.then((_) {}, onError: (_) {});
    return r;
  }

  Future<ScanOutcome> _scan(
    String plate, {
    bool exact = false,
    int section = 0,
  }) async {
    final d = await _database;
    final day = today();
    final alts = exact ? [plate] : lookalikes(plate);
    final now = _now();

    final dayCond = !_profile.simple && _profile.mode == PayMode.hours
        ? 'v.paid_at IS NULL AND (v.paid_until = 0 OR v.day = ?)'
        : 'v.day = ?';
    final ex = await d.rawQuery(
      '$_sel WHERE ve.plate IN (${_qs(alts.length)}) AND $dayCond '
      'ORDER BY (ve.plate = ?) DESC LIMIT 1',
      [...alts, day, plate],
    );
    if (ex.isNotEmpty) {
      await d.update(
        'vehicles',
        {'last_scan': now},
        where: 'plate = ?',
        whereArgs: [ex.first['plate']],
      );
      return ScanOutcome(Visit.fromMap(ex.first), isNew: false);
    }

    // known vehicle (look-alike safe) or a new one
    final vr = await d.query(
      'vehicles',
      where: 'plate IN (${_qs(alts.length)})',
      whereArgs: alts,
      orderBy: "(plate = '$plate') DESC, last_scan DESC",
      limit: 1,
    );
    int vid;
    var vplate = plate;
    String? color;
    String vtype;
    var owed = 0;
    var owedAmt = 0.0;
    if (vr.isEmpty) {
      vtype = vehicleTypeOf(plate);
      vid = await d.insert('vehicles', {
        'plate': plate,
        'vtype': vtype,
        'last_scan': now,
        'updated_at': now,
        'synced': 0,
      });
      if (_profile.isJoin) await _markNewVeh('$plate|$day');
    } else {
      final r = vr.first;
      vid = r['id'] as int;
      vplate = r['plate'] as String;
      color = r['color'] as String?;
      vtype = (r['vtype'] as String?) ?? vehicleTypeOf(vplate);
      owed = r['owed_n'] as int;
      owedAmt = (r['owed_amt'] as num).toDouble();
      await d.update(
        'vehicles',
        {'last_scan': now},
        where: 'id = ?',
        whereArgs: [vid],
      );
    }

    var until = 0;
    if (_profile.simple || _profile.isExempt(vplate)) {
      final n = DateTime.now();
      until = DateTime(n.year, n.month, n.day + 1).millisecondsSinceEpoch;
    }
    String? subName;
    if (!_profile.simple && _profile.subscription) {
      final s = await d.query(
        'subs',
        where: 'plate IN (${_qs(alts.length)})',
        whereArgs: alts,
        orderBy: 'until DESC',
        limit: 1,
      );
      if (s.isNotEmpty && (s.first['until'] as int) > now) {
        until = s.first['until'] as int;
        subName = s.first['name'] as String?;
      }
    }
    final due =
        (until == 0 && !_profile.simple && _profile.mode != PayMode.hours)
        ? _profile.forSection(section).priceFor(vtype)
        : 0.0;
    final id = await d.insert('visits', {
      'section': section,
      'vehicle_id': vid,
      'day': day,
      'scan_at': now,
      'paid_until': until,
      'due': due,
      'own': 1,
      'updated_at': now,
      'synced': 0,
    });
    if (until == 0) await _owe(d, vid, 1, due);
    if (until == 0 && due > 0 && _profile.advance) {
      final nv = await _autoAdvance(
        Visit(
          id: id,
          plate: vplate,
          day: day,
          scanAt: now,
          color: color,
          vtype: vtype,
          due: due,
          owed: owed,
          owedAmt: owedAmt,
          own: true,
          section: section,
        ),
      );
      return ScanOutcome(nv, isNew: true, newVehicle: vr.isEmpty);
    }
    return ScanOutcome(
      Visit(
        id: id,
        plate: vplate,
        day: day,
        scanAt: now,
        paidUntil: until,
        subName: subName,
        color: color,
        vtype: vtype,
        due: due,
        owed: owed,
        owedAmt: owedAmt,
        own: true,
        section: section,
      ),
      isNew: true,
      newVehicle: vr.isEmpty,
    );
  }

  /// Take a payment according to the profile's mode and the vehicle's price.
  Future<Visit> pay(
    Visit v, {
    double? price,
    String method = 'Cash',
    String note = '',
  }) async {
    if (!_profile.canPay) return v;
    final db = await _database;
    final saved = await db.transaction((d) async {
      final now = _now();
      final pr = _profile;
      var until = 0;
      switch (pr.mode) {
        case PayMode.day:
          final s = v.day.split('-').map(int.parse).toList();
          until = DateTime(s[0], s[1], s[2] + 1).millisecondsSinceEpoch;
          break;
        case PayMode.hours:
          // time OUT: the fee is charged for the time since the scan (IN)
          final n = DateTime.now();
          until = DateTime(n.year, n.month, n.day + 1).millisecondsSinceEpoch;
          break;
      }
      final fee =
          price ??
          (pr.mode == PayMode.hours
              ? pr.forSection(v.section).feeBetween(v.vtype, v.scanAt, now)
              : pr.forSection(v.section).priceFor(v.vtype));
      if (!fee.isFinite || fee < 0) throw ArgumentError('Invalid charge');
      final amount = v.amount + fee;
      final before = await d.query(
        'visits',
        columns: ['vehicle_id', 'paid_until', 'due', 'amount', 'paid_at'],
        where: 'id = ?',
        whereArgs: [v.id],
        limit: 1,
      );
      if (before.isEmpty ||
          before.first['paid_at'] != v.paidAt ||
          before.first['amount'] != v.amount ||
          before.first['paid_until'] != v.paidUntil ||
          v.paid)
        return v;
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
      if (before.isNotEmpty && before.first['paid_until'] == 0 && until > 0) {
        await _owe(
          d,
          before.first['vehicle_id'] as int,
          -1,
          -(before.first['due'] as num).toDouble(),
        );
      }
      if (pr.mode == PayMode.hours && pr.advance && fee > 0) {
        final r = await d.query(
          'vehicles',
          columns: ['advance'],
          where: 'plate = ?',
          whereArgs: [v.plate],
          limit: 1,
        );
        final bal = r.isEmpty ? 0.0 : (r.first['advance'] as num).toDouble();
        if (bal >= fee) {
          method = 'Advance';
          await d.insert('adv_sales', {
            'plate': v.plate,
            'day': today(),
            'amount': -fee,
          });
          await d.rawUpdate(
            'UPDATE vehicles SET advance=advance-?,updated_at=?,synced=0 WHERE plate=?',
            [fee, now, v.plate],
          );
        }
      }
      if (pr.usesCheckout)
        await d.insert('ledger', {
          'at': now,
          'visit': v.id,
          'plate': v.plate,
          'cents': (fee * 100).round(),
          'method': method,
          'note': note,
        });
      return v.copyWith(paidAt: now, paidUntil: until, amount: amount);
    });
    if (!identical(saved, v))
      await audit(
        'Payment · ${v.plate} · $method · ${(saved.amount - v.amount).toStringAsFixed(2)}',
      );
    return saved;
  }

  /// Hourly mode: a vehicle that already went OUT today comes IN again.
  /// The time starts over; money already paid today is kept.
  Future<Visit> reIn(Visit v) async {
    final d = await _database;
    final now = _now();
    await d.update(
      'visits',
      {
        'scan_at': now,
        'paid_at': null,
        'paid_until': 0,
        'updated_at': now,
        'synced': 0,
      },
      where: 'id = ?',
      whereArgs: [v.id],
    );
    final r = await d.query(
      'visits',
      columns: ['vehicle_id'],
      where: 'id = ?',
      whereArgs: [v.id],
      limit: 1,
    );
    if (r.isNotEmpty) await _owe(d, r.first['vehicle_id'] as int, 1, 0);
    return Visit(
      id: v.id,
      plate: v.plate,
      day: v.day,
      scanAt: now,
      amount: v.amount,
      color: v.color,
      vtype: v.vtype,
      due: v.due,
      owed: v.owed,
      owedAmt: v.owedAmt,
      own: v.own,
      section: v.section,
    );
  }

  /// If advance payments are on and the vehicle's balance covers this visit,
  /// pay the visit from the balance.
  Future<Visit> _autoAdvance(Visit v) async {
    if (!_profile.advance || v.paid || v.due <= 0) return v;
    final d = await _database;
    final r = await d.query(
      'vehicles',
      columns: ['advance'],
      where: 'plate = ?',
      whereArgs: [v.plate],
      limit: 1,
    );
    final bal = r.isEmpty ? 0.0 : (r.first['advance'] as num).toDouble();
    if (bal < v.due) return v;
    final nv = await pay(v, method: 'Advance');
    await addAdvance(v.plate, -(nv.amount - v.amount));
    return nv;
  }

  Future<List<Map<String, Object?>>> vehicleList({String q = ''}) async {
    final d = await _database;
    return d.rawQuery(
      'SELECT ve.*, '
      '(SELECT s.until FROM subs s WHERE s.plate = ve.plate) AS sub_until, '
      '(SELECT s.name FROM subs s WHERE s.plate = ve.plate) AS sub_name '
      'FROM vehicles ve${q.isEmpty ? '' : ' WHERE ve.plate LIKE ?'} '
      'ORDER BY ve.last_scan DESC LIMIT 200',
      [if (q.isNotEmpty) '%$q%'],
    );
  }

  /// A saved vehicle (or look-alike, as scan() matches) exists for [plate].
  Future<bool> hasVehicle(String plate, {bool exact = false}) async {
    final d = await _database;
    final a = exact ? [plate] : lookalikes(plate);
    final r = await d.query(
      'vehicles',
      columns: ['id'],
      where: 'plate IN (${_qs(a.length)})',
      whereArgs: a,
      limit: 1,
    );
    return r.isNotEmpty;
  }

  /// Use the unique plate index for the review instead of fetching the fleet.
  Future<Set<String>> savedReadings(
    String plate,
    List<String> alternatives,
  ) async {
    final c = {plate, ...confusables(plate), ...alternatives}.toList();
    final d = await _database;
    final r = await d.query(
      'vehicles',
      columns: ['plate'],
      where: 'plate IN (${_qs(c.length)})',
      whereArgs: c,
    );
    return {for (final x in r) x['plate'] as String};
  }

  /// Initial profile snapshot used to rank plausible plate readings.
  Future<Set<String>> knownPlates() async {
    final d = await _database;
    final r = await d.query('vehicles', columns: ['plate']);
    return {for (final x in r) x['plate'] as String};
  }

  /// Add (or remove, with a negative amount) advance payment money.
  Future<void> addAdvance(String plate, double amount) async {
    final d = await _database;
    if (amount != 0) {
      await d.insert('adv_sales', {
        'plate': plate,
        'day': today(),
        'amount': amount,
      });
    }
    await d.rawUpdate(
      'UPDATE vehicles SET advance = MAX(0, advance + ?), updated_at = ?, synced = 0 WHERE plate = ?',
      [amount, _now(), plate],
    );
  }

  /// Lets a plate be set up (exempt, advance...) before it is ever scanned.
  Future<void> ensureVehicle(String plate) async {
    final d = await _database;
    await d.insert('vehicles', {
      'plate': plate,
      'vtype': vehicleTypeOf(plate),
      'last_scan': _now(),
      'updated_at': _now(),
      'synced': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Pay ALL earlier unpaid visits of this vehicle (also debts whose rows the
  /// monthly cleanup already deleted), at the prices locked on their days.
  /// The money is counted on this visit.
  Future<Visit> payDebts(Visit v) async {
    final d = await _database;
    return d.transaction<Visit>((t) async {
      final now = _now();
      final cur = (await t.query(
        'visits',
        columns: ['vehicle_id', 'paid_until', 'amount', 'due'],
        where: 'id = ?',
        whereArgs: [v.id],
        limit: 1,
      )).first;
      final vid = cur['vehicle_id'] as int;
      final own = (cur['paid_until'] as int) == 0 ? 1 : 0;
      final ownDue = own == 1 ? (cur['due'] as num).toDouble() : 0.0;
      final veh = await t.query(
        'vehicles',
        columns: ['owed_n', 'owed_amt'],
        where: 'id = ?',
        whereArgs: [vid],
        limit: 1,
      );
      final n = (veh.first['owed_n'] as int) - own;
      if (n <= 0) return v.copyWith(owed: 0, owedAmt: 0);
      final money = (veh.first['owed_amt'] as num).toDouble() - ownDue;
      final old = await t.query(
        'visits',
        columns: ['id', 'day'],
        where: 'vehicle_id = ? AND day < ? AND paid_until = 0',
        whereArgs: [vid, v.day],
      );
      for (final r in old) {
        final s = (r['day'] as String).split('-').map(int.parse).toList();
        await t.update(
          'visits',
          {
            'paid_at': now,
            'paid_until': DateTime(s[0], s[1], s[2] + 1).millisecondsSinceEpoch,
            'updated_at': now,
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [r['id']],
        );
      }
      final amount =
          (cur['amount'] as num).toDouble() + (money > 0 ? money : 0);
      await t.update(
        'visits',
        {'amount': amount, 'updated_at': now, 'synced': 0},
        where: 'id = ?',
        whereArgs: [v.id],
      );
      await t.update(
        'vehicles',
        {'owed_n': own, 'owed_amt': ownDue, 'updated_at': now, 'synced': 0},
        where: 'id = ?',
        whereArgs: [vid],
      );
      return v.copyWith(amount: amount, owed: 0, owedAmt: 0);
    });
  }

  /// Earlier unpaid visits of this vehicle, newest first (Unpaid dialog).
  Future<List<Visit>> unpaidEarlier(Visit v) async {
    final d = await _database;
    final rows = await d.rawQuery(
      '$_sel WHERE v.vehicle_id = (SELECT vehicle_id FROM visits WHERE id = ?) '
      'AND v.day < ? AND v.paid_until = 0 ORDER BY v.day DESC',
      [v.id, v.day],
    );
    return rows.map(Visit.fromMap).toList();
  }

  /// Pay ONE earlier unpaid visit. Its locked price is counted on [v] (today's).
  Future<Visit> payOne(Visit v, int oldId) async {
    final d = await _database;
    return d.transaction<Visit>((t) async {
      final now = _now();
      final r = await t.query(
        'visits',
        columns: ['vehicle_id', 'day', 'paid_until', 'due'],
        where: 'id = ?',
        whereArgs: [oldId],
        limit: 1,
      );
      if (r.isEmpty || (r.first['paid_until'] as int) != 0) return v;
      final due = (r.first['due'] as num).toDouble();
      final s = (r.first['day'] as String).split('-').map(int.parse).toList();
      await t.update(
        'visits',
        {
          'paid_at': now,
          'paid_until': DateTime(s[0], s[1], s[2] + 1).millisecondsSinceEpoch,
          'updated_at': now,
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [oldId],
      );
      final cur = await t.query(
        'visits',
        columns: ['amount'],
        where: 'id = ?',
        whereArgs: [v.id],
        limit: 1,
      );
      final amount = (cur.first['amount'] as num).toDouble() + due;
      await t.update(
        'visits',
        {'amount': amount, 'updated_at': now, 'synced': 0},
        where: 'id = ?',
        whereArgs: [v.id],
      );
      await _owe(t, r.first['vehicle_id'] as int, -1, -due);
      return v.copyWith(
        amount: amount,
        owed: v.owed > 0 ? v.owed - 1 : 0,
        owedAmt: v.owedAmt > due ? v.owedAmt - due : 0,
      );
    });
  }

  /// Type and color live on the vehicle, so the change applies to every day.
  /// An unpaid visit of TODAY is re-priced for the new type; earlier days keep
  /// the price they were locked at.
  Future<Visit> setVtype(Visit v, String t) async {
    final d = await _database;
    await d.update(
      'vehicles',
      {'vtype': t, 'updated_at': _now(), 'synced': 0},
      where: 'plate = ?',
      whereArgs: [v.plate],
    );
    final cur = await d.query(
      'visits',
      columns: ['vehicle_id', 'paid_until', 'due'],
      where: 'id = ?',
      whereArgs: [v.id],
      limit: 1,
    );
    var due = v.due;
    if (cur.isNotEmpty && cur.first['paid_until'] == 0 && v.day == today()) {
      due = _profile.forSection(v.section).priceFor(t);
      final old = (cur.first['due'] as num).toDouble();
      await d.update(
        'visits',
        {'due': due},
        where: 'id = ?',
        whereArgs: [v.id],
      );
      await _owe(d, cur.first['vehicle_id'] as int, 0, due - old);
    }
    await _touchToday(v.plate);
    return v.copyWith(vtype: t, due: due);
  }

  Future<Visit> addExtra(Visit v, double x, {String name = 'Extra'}) async {
    final d = await _database;
    final amount = v.amount + x;
    await d.insert('extra_sales', {
      'plate': v.plate,
      'day': v.day,
      'vtype': v.vtype,
      'name': name,
      'amount': x,
    });
    await d.update(
      'visits',
      {'amount': amount, 'updated_at': _now(), 'synced': 0},
      where: 'id = ?',
      whereArgs: [v.id],
    );
    return v.copyWith(amount: amount);
  }

  /// Edit dialog: set paid / unpaid and the amount paid.
  Future<Visit> editPay(Visit v, bool paid, double amount) async {
    final d = await _database;
    var cur = v;
    final unpay = !paid && v.paid;
    if (paid && !v.paid) cur = await pay(v, price: 0);
    if (unpay) {
      final b = await d.query(
        'visits',
        columns: ['vehicle_id', 'due'],
        where: 'id = ?',
        whereArgs: [v.id],
        limit: 1,
      );
      if (b.isNotEmpty) {
        await _owe(
          d,
          b.first['vehicle_id'] as int,
          1,
          (b.first['due'] as num).toDouble(),
        );
      }
    }
    final a = paid ? amount : 0.0;
    await d.update(
      'visits',
      {
        if (unpay) 'paid_at': null,
        if (unpay) 'paid_until': 0,
        'amount': a,
        'updated_at': _now(),
        'synced': 0,
      },
      where: 'id = ?',
      whereArgs: [v.id],
    );
    return cur.copyWith(amount: a, paidUntil: unpay ? 0 : null);
  }

  Future<Visit> setColor(Visit v, String color) async {
    final d = await _database;
    await d.update(
      'vehicles',
      {'color': color, 'updated_at': _now(), 'synced': 0},
      where: 'plate = ?',
      whereArgs: [v.plate],
    );
    await _touchToday(v.plate);
    return v.copyWith(color: color);
  }

  /// Fix a misread plate: moves this visit to the right vehicle (created if
  /// new). Merges into an existing same-day visit of that vehicle if any.
  Future<Visit> updatePlate(
    Visit v,
    String newPlate, {
    bool keepOld = false,
  }) async {
    final r = await _updatePlate(v, newPlate, keepOld: keepOld);
    if (newPlate != v.plate) await _pendingDel(v.plate, v.day);
    return r;
  }

  Future<Visit> _updatePlate(
    Visit v,
    String newPlate, {
    bool keepOld = false,
  }) async {
    final d = await _database;
    if (newPlate == v.plate) return v;
    return d.transaction<Visit>((t) async {
      final now = _now();
      final cur = (await t.query(
        'visits',
        columns: ['vehicle_id', 'due'],
        where: 'id = ?',
        whereArgs: [v.id],
        limit: 1,
      )).first;
      final oldId = cur['vehicle_id'] as int;
      final vUnpaid = v.paidUntil == 0 ? 1 : 0;
      final vDue = vUnpaid == 1 ? (cur['due'] as num).toDouble() : 0.0;
      final tr = await t.query(
        'vehicles',
        where: 'plate = ?',
        whereArgs: [newPlate],
        limit: 1,
      );
      int newId;
      if (tr.isEmpty) {
        newId = await t.insert('vehicles', {
          'plate': newPlate,
          'vtype': v.vtype,
          'color': v.color,
          'last_scan': v.scanAt,
          'updated_at': now,
          'synced': 0,
        });
      } else {
        newId = tr.first['id'] as int;
        await t.rawUpdate(
          'UPDATE vehicles SET last_scan = MAX(last_scan, ?) WHERE id = ?',
          [v.scanAt, newId],
        );
        if (tr.first['color'] == null && v.color != null) {
          await t.update(
            'vehicles',
            {'color': v.color, 'updated_at': now, 'synced': 0},
            where: 'id = ?',
            whereArgs: [newId],
          );
        }
      }

      final rows = await t.rawQuery(
        '$_sel WHERE v.vehicle_id = ? AND v.day = ? AND v.id != ? LIMIT 1',
        [newId, v.day, v.id],
      );
      int resId;
      if (rows.isEmpty) {
        await t.update(
          'visits',
          {'vehicle_id': newId, 'updated_at': now, 'synced': 0},
          where: 'id = ?',
          whereArgs: [v.id],
        );
        await _owe(t, oldId, -vUnpaid, -vDue);
        await _owe(t, newId, vUnpaid, vDue);
        resId = v.id;
      } else {
        // that plate already has a record today: keep it exactly as it is and
        // just drop the misread one (no merging of paid / unpaid / amounts)
        final o = Visit.fromMap(rows.first);
        await t.delete('visits', where: 'id = ?', whereArgs: [v.id]);
        await _owe(t, oldId, -vUnpaid, -vDue);
        resId = o.id;
      }

      // old (misread) plate has no visits left: move its subscription, drop it
      final left =
          Sqflite.firstIntValue(
            await t.rawQuery(
              'SELECT COUNT(*) FROM visits WHERE vehicle_id = ?',
              [oldId],
            ),
          ) ??
          0;
      if (left == 0 && !keepOld) {
        await t.update(
          'subs',
          {'plate': newPlate},
          where: 'plate = ?',
          whereArgs: [v.plate],
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await t.delete('vehicles', where: 'id = ?', whereArgs: [oldId]);
      }
      final fresh = await t.rawQuery('$_sel WHERE v.id = ?', [resId]);
      return Visit.fromMap(fresh.first);
    });
  }

  // Undo is limited to an original, unchanged local visit. Never undo
  // payments, amounts, a space assignment or another vehicle's data.
  Future<bool> undoScan(ScanOutcome out, int slot) async {
    final v = out.visit;
    if (_profile.slot != slot ||
        _profile.isJoin ||
        !_profile.on('quickUndo') ||
        !out.isNew ||
        !v.own ||
        v.amount != 0 ||
        v.paidAt != null ||
        _profile.on('parking') ||
        _now() - v.scanAt > 30000)
      return false;
    final d = await _database;
    if (_profile.slot != slot) return false;
    final undone = await d.transaction((t) async {
      final rows = await t.rawQuery(
        '''SELECT v.vehicle_id FROM visits v JOIN vehicles ve ON ve.id=v.vehicle_id
        WHERE v.id=? AND v.scan_at=? AND v.updated_at=v.scan_at AND v.own=1 AND v.synced=0
        AND v.id=(SELECT MAX(id) FROM visits) AND ve.plate=? AND v.day=?
        AND v.paid_at IS NULL AND v.amount=0 AND v.paid_until=? AND ve.last_scan=v.scan_at
        AND NOT EXISTS (SELECT 1 FROM ledger WHERE visit=v.id)
        AND NOT EXISTS (SELECT 1 FROM extra_sales WHERE plate=ve.plate AND day=v.day)
        AND NOT EXISTS (SELECT 1 FROM spaces WHERE plate=ve.plate)''',
        [v.id, v.scanAt, v.plate, v.day, v.paidUntil],
      );
      if (rows.isEmpty) return false;
      final vid = rows.first['vehicle_id'] as int;
      if (v.paidUntil == 0) await _owe(t, vid, -1, -v.due);
      await t.delete('photos', where: 'visit=?', whereArgs: [v.id]);
      await t.delete('visits', where: 'id=?', whereArgs: [v.id]);
      if (out.newVehicle)
        await t.delete(
          'vehicles',
          where: '''id=? AND advance=0 AND owed_n=0
        AND NOT EXISTS (SELECT 1 FROM visits WHERE vehicle_id=?)
        AND NOT EXISTS (SELECT 1 FROM subs WHERE plate=?)''',
          whereArgs: [vid, vid, v.plate],
        );
      await t.rawUpdate(
        'UPDATE vehicles SET last_scan=COALESCE((SELECT MAX(scan_at) FROM visits WHERE vehicle_id=?),0) WHERE id=?',
        [vid, vid],
      );
      return true;
    });
    if (undone && _profile.slot == slot) await audit('Undo · ${v.plate}');
    return undone;
  }

  Future<void> rememberCorrection(String raw, String chosen, int slot) async {
    if (_profile.slot != slot ||
        _profile.isJoin ||
        !_profile.on('learn') ||
        raw == chosen ||
        !closeReading(raw, chosen))
      return;
    final d = await _database;
    if (_profile.slot != slot) return;
    await d.transaction((t) async {
      await t.insert('reading_hints', {
        'raw': raw,
        'corrected': chosen,
        'at': _now(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await t.execute(
        'DELETE FROM reading_hints WHERE raw IN (SELECT raw FROM reading_hints ORDER BY at DESC LIMIT -1 OFFSET 200)',
      );
    });
  }

  Future<String?> correctionFor(String raw) async {
    if (_profile.isJoin || !_profile.on('learn')) return null;
    final d = await _database;
    final r = await d.rawQuery(
      'SELECT corrected FROM reading_hints JOIN vehicles ON plate=corrected WHERE raw=?',
      [raw],
    );
    return r.isEmpty ? null : r.first['corrected'] as String;
  }

  Future<bool> deleteVisit(int id) async {
    if (!_profile.canRemove) return false;
    final d = await _database;
    if (_profile.isJoin) {
      await refreshDeletable();
      if (!_deletable.contains(id)) return false;
    }
    final pr = await d.rawQuery(
      'SELECT ve.plate, v.day FROM visits v JOIN vehicles ve ON ve.id = v.vehicle_id WHERE v.id = ?',
      [id],
    );
    await _deleteVisit(id);
    await d.delete('photos', where: 'visit=?', whereArgs: [id]);
    if (pr.isNotEmpty) {
      await audit("Deleted · ${pr.first['plate']}");
      await d.delete(
        'extra_sales',
        where: 'plate = ? AND day = ?',
        whereArgs: [pr.first['plate'], pr.first['day']],
      );
      await _pendingDel(pr.first['plate'] as String, pr.first['day'] as String);
    }
    return true;
  }

  Future<void> _deleteVisit(int id) async {
    final d = await _database;
    await d.transaction((t) async {
      final r = await t.query(
        'visits',
        columns: ['vehicle_id', 'paid_until', 'due'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (r.isEmpty) return;
      if (r.first['paid_until'] == 0) {
        await _owe(
          t,
          r.first['vehicle_id'] as int,
          -1,
          -(r.first['due'] as num).toDouble(),
        );
      }
      await t.delete('visits', where: 'id = ?', whereArgs: [id]);
      await t.delete(
        'vehicles',
        where: 'owed_n = 0 AND id NOT IN (SELECT vehicle_id FROM visits)',
      );
    });
  }

  Future<List<Visit>> allVisits({String q = ''}) async {
    final d = await _database;
    final rows = await d.rawQuery(
      '$_sel${q.isEmpty ? '' : ' WHERE ve.plate LIKE ?'} ORDER BY v.day DESC, v.id DESC',
      [if (q.isNotEmpty) '%$q%'],
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<Visit>> allUnpaid({String q = ''}) async {
    final d = await _database;
    final rows = await d.rawQuery(
      '$_sel WHERE (v.paid_until = 0 OR (v.day = ? AND v.paid_until <= ?))'
      '${q.isEmpty ? '' : ' AND ve.plate LIKE ?'} ORDER BY v.day DESC, v.id DESC',
      [today(), _now(), if (q.isNotEmpty) '%$q%'],
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<Map<String, Object?>>> monthTotals() async {
    final d = await _database;
    return d.rawQuery(
      'SELECT substr(day,1,7) AS m, SUM(amount) AS s, COUNT(DISTINCT day) AS n FROM visits GROUP BY m ORDER BY m DESC',
    );
  }

  Future<List<Visit>> visitsInMonth(String ym) async {
    final d = await _database;
    final rows = await d.rawQuery(
      '$_sel WHERE v.day >= ? AND v.day < ? ORDER BY v.day, v.id',
      ['$ym-00', '$ym-99'],
    );
    return rows.map(Visit.fromMap).toList();
  }

  Future<List<String>> daysWithData() async {
    final d = await _database;
    final r = await d.rawQuery('SELECT DISTINCT day FROM visits');
    return r.map((e) => e['day'] as String).toList();
  }

  Future<List<Visit>> visitsOn(String day, {String q = ''}) async {
    final d = await _database;
    final rows = await d.rawQuery(
      '$_sel WHERE v.day = ?${q.isEmpty ? '' : ' AND ve.plate LIKE ?'} ORDER BY v.id DESC',
      [day, if (q.isNotEmpty) '%$q%'],
    );
    return rows.map(Visit.fromMap).toList();
  }

  /// Keep filtering and counting in SQLite. A day/id cursor lets a new
  /// arrival at the top of the list leave subsequent pages in order.
  Future<({List<Visit> rows, int? total})> visitPage({
    required String day,
    String q = '',
    bool unpaid = false,
    String? type,
    String? color,
    int? from,
    int? to,
    Visit? before,
    int limit = 75,
  }) async {
    final d = await _database;
    final now = _now();
    final terms = <String>[];
    final args = <Object?>[];
    if (unpaid && !_profile.isJoin) {
      terms.add('(v.paid_until=0 OR (v.day=? AND v.paid_until<=?))');
      args.addAll([today(), now]);
    } else {
      terms.add('v.day=?');
      args.add(day);
      if (unpaid) {
        terms.add('v.paid_until<=?');
        args.add(now);
      }
    }
    if (q.isNotEmpty) {
      terms.add('ve.plate LIKE ?');
      args.add('%$q%');
    }
    if (type != null) {
      terms.add("COALESCE(ve.vtype,'car')=?");
      args.add(type);
    }
    if (color != null) {
      terms.add("COALESCE(ve.color,'')=?");
      args.add(color);
    }
    if (from != null && to != null) {
      const m =
          "(CAST(strftime('%H',v.scan_at/1000,'unixepoch','localtime') AS INTEGER)*60+CAST(strftime('%M',v.scan_at/1000,'unixepoch','localtime') AS INTEGER))";
      terms.add(from <= to ? '$m BETWEEN ? AND ?' : '($m>=? OR $m<=?)');
      args.addAll([from, to]);
    }
    final b = d.batch();
    if (before == null) {
      b.rawQuery(
        "SELECT COUNT(*) FROM visits v JOIN vehicles ve ON ve.id=v.vehicle_id WHERE ${terms.join(" AND ")}",
        List.of(args),
      );
    } else {
      terms.add('(v.day<? OR (v.day=? AND v.id<?))');
      args.addAll([before.day, before.day, before.id]);
    }
    b.rawQuery(
      "$_sel WHERE ${terms.join(" AND ")} ORDER BY v.day DESC,v.id DESC LIMIT ?",
      [...args, limit],
    );
    final results = await b.commit();
    final rows = (results.last as List)
        .cast<Map<String, Object?>>()
        .map(Visit.fromMap)
        .toList();
    return (
      rows: rows,
      total: before == null
          ? ((results.first as List).single as Map).values.first as int
          : null,
    );
  }

  Future<int> pendingCount() async {
    if (!_profile.isJoin) return 0;
    final d = await _database;
    final rows = await d.rawQuery(
      'SELECT (SELECT COUNT(*) FROM visits WHERE synced=0)+(SELECT COUNT(*) FROM subs WHERE synced=0)',
    );
    return (Sqflite.firstIntValue(rows) ?? 0) +
        ((await SharedPreferences.getInstance())
                .getStringList('pending_del')
                ?.length ??
            0);
  }

  // ---------------- sync (see sync.dart) ----------------

  Set<int> _deletable = {};

  /// A Join may delete only its own, not yet synced scans of a vehicle it
  /// just added. Once synced, or for an existing vehicle, it is locked.
  bool canDelete(Visit v) =>
      _profile.canRemove && (!_profile.isJoin || _deletable.contains(v.id));

  Future<void> _markNewVeh(String key) async {
    final sp = await SharedPreferences.getInstance();
    final day = key.split('|').last;
    final l = (sp.getStringList('new_veh') ?? <String>[])
        .where((e) => e.endsWith('|$day') && e != key)
        .toList();
    await sp.setStringList('new_veh', [...l, key]);
  }

  Future<void> refreshDeletable() async {
    if (!_profile.isJoin) return;
    final d = await _database;
    final sp = await SharedPreferences.getInstance();
    final fresh = (sp.getStringList('new_veh') ?? const <String>[]).toSet();
    final r = await d.rawQuery(
      'SELECT v.id, ve.plate, v.day FROM visits v '
      'JOIN vehicles ve ON ve.id = v.vehicle_id WHERE v.own = 1',
    );
    _deletable = {
      for (final x in r)
        if (fresh.contains('${x['plate']}|${x['day']}')) x['id'] as int,
    };
  }

  Future<void> _pendingDel(String plate, String day) async {
    if (!_profile.isJoin) return;
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList('pending_del', [
      ...?sp.getStringList('pending_del'),
      '$plate|$day',
    ]);
  }

  /// Bump today's visit of [plate] so a color/type change gets synced.
  Future<void> _touchToday(String plate) async {
    final d = await _database;
    await d.rawUpdate(
      'UPDATE visits SET updated_at = ?, synced = 0 WHERE day = ? AND vehicle_id = (SELECT id FROM vehicles WHERE plate = ?)',
      [_now(), today(), plate],
    );
  }

  /// Records to send. forJoin: Host -> Join ([since] = Host-clock marker of the
  /// last sync, 0 = first sync: today + unpaid only). Otherwise Join -> Host:
  /// everything not synced yet.
  Future<List<Map<String, Object?>>> syncExport({
    required bool forJoin,
    int since = 0,
    bool all = false,
  }) async {
    final d = await _database;
    final first = forJoin && since == 0;
    final String where, sw;
    final List<Object?> args, sargs;
    if (all) {
      where = '1 = 1';
      sw = '1 = 1';
      args = [];
      sargs = [];
    } else if (!forJoin) {
      where = 'v.synced = 0';
      sw = 'synced = 0';
      args = [];
      sargs = [];
    } else if (first) {
      where = '(v.day = ? OR v.paid_until = 0)';
      sw = 'until > ?';
      args = [today()];
      sargs = [_now()];
    } else {
      where = 'v.updated_at >= ?';
      sw = 'updated_at >= ?';
      args = [since];
      sargs = [since];
    }
    final rows = await d.rawQuery(
      'SELECT ve.plate, ve.vtype, ve.color, ve.last_scan, v.day, v.scan_at, '
      'v.paid_at, v.paid_until, v.amount, v.due, v.section '
      'FROM visits v JOIN vehicles ve ON ve.id = v.vehicle_id WHERE $where',
      args,
    );
    final xr = rows.isEmpty
        ? const <Map<String, Object?>>[]
        : await d.rawQuery(
            '''SELECT x.plate, x.day, x.vtype, x.name, x.amount FROM extra_sales x
      JOIN (SELECT DISTINCT ve.plate,v.day FROM visits v JOIN vehicles ve ON ve.id=v.vehicle_id WHERE $where) changed
      ON x.plate=changed.plate AND x.day=changed.day''',
            args,
          );
    final xs = <String, List<Map<String, Object?>>>{};
    for (final x in xr) {
      (xs['${x['plate']}|${x['day']}'] ??= []).add({
        'v': x['vtype'],
        'n': x['name'],
        'a': x['amount'],
      });
    }
    final out = <Map<String, Object?>>[
      for (final r in rows)
        {
          'p': r['plate'],
          'vt': r['vtype'],
          'c': r['color'],
          'ls': r['last_scan'],
          'd': r['day'],
          's': r['scan_at'],
          'pa': r['paid_at'],
          'pu': r['paid_until'],
          'a': r['amount'],
          'du': r['due'],
          'section': r['section'],
          'x': xs['${r['plate']}|${r['day']}'] ?? const [],
        },
    ];
    final subs = await d.rawQuery(
      'SELECT plate, until, name FROM subs WHERE $sw',
      sargs,
    );
    for (final s in subs) {
      out.add({'sub': true, 'p': s['plate'], 'u': s['until'], 'n': s['name']});
    }
    return out;
  }

  /// Merge records from the peer. fromHost = true on the Join device.
  /// Paid wins, the larger amount wins, the earliest scan time wins.
  final _fresh = <String>[];

  Future<void> syncApply(List<dynamic> recs, {required bool fromHost}) async {
    _fresh.clear();
    await _applyRecs(recs, fromHost: fromHost);
    if (!_profile.advance) return;
    for (final k in List<String>.of(_fresh)) {
      final i = k.lastIndexOf('|');
      final plate = k.substring(0, i);
      for (final v in await visitsOn(k.substring(i + 1), q: plate)) {
        if (v.plate == plate) await _autoAdvance(v);
      }
    }
    _fresh.clear();
  }

  Future<void> _applyRecs(List<dynamic> recs, {required bool fromHost}) async {
    final d = await _database;
    await d.transaction((t) async {
      final now = _now();
      for (final raw in recs) {
        final r = raw as Map<String, dynamic>;
        final restricted =
            !fromHost &&
            (_profile.on('scanOnly') ||
                _profile.on('noPrices') ||
                _profile.simple);
        if (!fromHost && r['sub'] == true) continue;
        if (r['sub'] == true) {
          final sp = r['p'] as String;
          final su = r['u'] as int;
          final c = await t.query(
            'subs',
            where: 'plate = ?',
            whereArgs: [sp],
            limit: 1,
          );
          if (c.isEmpty || su > (c.first['until'] as int)) {
            await t.insert('subs', {
              'plate': sp,
              'until': su,
              'name': r['n'],
              'updated_at': now,
              'synced': fromHost ? 1 : 0,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          continue;
        }
        final plate = r['p'] as String;
        final day = r['d'] as String;
        var vChanged = false;
        final vr = await t.query(
          'vehicles',
          where: 'plate = ?',
          whereArgs: [plate],
          limit: 1,
        );
        int vid;
        if (vr.isEmpty) {
          vid = await t.insert('vehicles', {
            'plate': plate,
            'vtype': r['vt'],
            'color': r['c'],
            'last_scan': (r['ls'] as int?) ?? 0,
            'updated_at': now,
            'synced': 1,
          });
        } else {
          vid = vr.first['id'] as int;
          final up = <String, Object?>{};
          final ls = (r['ls'] as int?) ?? 0;
          if (ls > (vr.first['last_scan'] as int)) up['last_scan'] = ls;
          if (r['vt'] != null &&
              r['vt'] != vr.first['vtype'] &&
              (fromHost ||
                  (!_profile.on('noEdit') && vr.first['vtype'] == null))) {
            up['vtype'] = r['vt'];
          }
          if (r['c'] != null &&
              r['c'] != vr.first['color'] &&
              (fromHost ||
                  (!_profile.on('noEdit') && vr.first['color'] == null))) {
            up['color'] = r['c'];
          }
          if (up.isNotEmpty) {
            vChanged = true;
            up['updated_at'] = now;
            await t.update('vehicles', up, where: 'id = ?', whereArgs: [vid]);
          }
        }
        final rScan = r['s'] as int;
        final rPaidAt = restricted ? null : r['pa'] as int?;
        var rUntil = restricted ? 0 : r['pu'] as int;
        if (restricted) {
          if (_profile.simple || _profile.isExempt(plate)) {
            rUntil = DateTime.parse(day)
                .add(const Duration(days: 1))
                .millisecondsSinceEpoch;
          } else if (_profile.subscription) {
            final sub = await t.query(
              'subs',
              where: 'plate=? AND until>?',
              whereArgs: [plate, now],
            );
            if (sub.isNotEmpty) rUntil = sub.first['until'] as int;
          }
        }
        final rAmt = restricted ? 0.0 : (r['a'] as num).toDouble();
        final rDue = restricted
            ? (rUntil == 0 && _profile.mode == PayMode.day
                  ? _profile
                        .forSection((r['section'] as int?) ?? 0)
                        .priceFor(r['vt'] ?? 'car')
                  : 0.0)
            : (r['du'] as num).toDouble();
        final rx = restricted ? const [] : (r['x'] as List?) ?? const [];
        if (rx.isNotEmpty) {
          var inTotal = 0.0;
          for (final x in rx) {
            inTotal += ((x as Map)['a'] as num).toDouble();
          }
          final have =
              (await t.rawQuery(
                    'SELECT COALESCE(SUM(amount), 0) AS s FROM extra_sales '
                    'WHERE plate = ? AND day = ?',
                    [plate, day],
                  )).first['s']
                  as num;
          if (inTotal > have.toDouble()) {
            await t.delete(
              'extra_sales',
              where: 'plate = ? AND day = ?',
              whereArgs: [plate, day],
            );
            for (final x in rx) {
              final m = x as Map;
              await t.insert('extra_sales', {
                'plate': plate,
                'day': day,
                'vtype': (m['v'] as String?) ?? 'car',
                'name': (m['n'] as String?) ?? 'Extra',
                'amount': (m['a'] as num).toDouble(),
              });
            }
          }
        }
        final ex = await t.query(
          'visits',
          where: 'vehicle_id = ? AND day = ?',
          whereArgs: [vid, day],
          limit: 1,
        );
        if (restricted && ex.isNotEmpty) continue;
        if (ex.isEmpty) {
          await t.insert('visits', {
            'section': r['section'] ?? 0,
            'vehicle_id': vid,
            'day': day,
            'scan_at': rScan,
            'paid_at': rPaidAt,
            'paid_until': rUntil,
            'amount': rAmt,
            'due': rDue,
            'own': 0,
            'updated_at': now,
            'synced': fromHost ? 1 : 0,
          });
          if (rUntil == 0) await _owe(t, vid, 1, rDue);
          if (!fromHost && rUntil == 0) _fresh.add('$plate|$day');
          continue;
        }
        final e = ex.first;
        final eUntil = e['paid_until'] as int;
        final eDue = (e['due'] as num).toDouble();
        final eAmt = (e['amount'] as num).toDouble();
        final eScan = e['scan_at'] as int;
        final ePaidAt = e['paid_at'] as int?;
        final mScan = eScan < rScan ? eScan : rScan;
        final mUntil = eUntil > rUntil ? eUntil : rUntil;
        final mAmt = eAmt > rAmt ? eAmt : rAmt;
        final mDue = eDue > rDue ? eDue : rDue;
        final mPaidAt = (ePaidAt ?? 0) >= (rPaidAt ?? 0) ? ePaidAt : rPaidAt;
        final same =
            mScan == eScan &&
            mUntil == eUntil &&
            mAmt == eAmt &&
            mDue == eDue &&
            mPaidAt == ePaidAt;
        if (same && !vChanged) continue;
        final matchesRemote =
            mScan == rScan &&
            mUntil == rUntil &&
            mAmt == rAmt &&
            mDue == rDue &&
            mPaidAt == rPaidAt;
        await t.update(
          'visits',
          {
            'scan_at': mScan,
            'paid_at': mPaidAt,
            'paid_until': mUntil,
            'amount': mAmt,
            'due': mDue,
            'updated_at': now,
            'synced': (fromHost && matchesRemote) ? 1 : 0,
          },
          where: 'id = ?',
          whereArgs: [e['id']],
        );
        final bn = eUntil == 0 ? 1 : 0, an = mUntil == 0 ? 1 : 0;
        final bd = eUntil == 0 ? eDue : 0.0, ad = mUntil == 0 ? mDue : 0.0;
        if (bn != an || bd != ad) await _owe(t, vid, an - bn, ad - bd);
      }
    });
  }

  /// Delete visits a Join removed ("plate|day" keys).
  Future<void> syncDeletes(List<dynamic> keys) async {
    if (keys.isEmpty) return;
    final d = await _database;
    await d.transaction((t) async {
      for (final k in keys) {
        final s = (k as String).split('|');
        final r = await t.rawQuery(
          'SELECT v.id, v.vehicle_id, v.paid_until, v.due FROM visits v '
          'JOIN vehicles ve ON ve.id = v.vehicle_id WHERE ve.plate = ? AND v.day = ?',
          [s[0], s[1]],
        );
        if (r.isEmpty) continue;
        if (r.first['paid_until'] == 0) {
          await _owe(
            t,
            r.first['vehicle_id'] as int,
            -1,
            -(r.first['due'] as num).toDouble(),
          );
        }
        await t.delete('visits', where: 'id = ?', whereArgs: [r.first['id']]);
      }
      await t.delete(
        'vehicles',
        where: 'owed_n = 0 AND id NOT IN (SELECT vehicle_id FROM visits)',
      );
    });
  }

  Future<void> syncMarkSent(int upTo) async {
    final d = await _database;
    if (_profile.isJoin) {
      final sent = await d.rawQuery(
        'SELECT ve.plate, v.day FROM visits v JOIN vehicles ve ON ve.id = v.vehicle_id '
        'WHERE v.synced = 0 AND v.updated_at <= ?',
        [upTo],
      );
      final gone = {for (final x in sent) '${x['plate']}|${x['day']}'};
      final sp = await SharedPreferences.getInstance();
      await sp.setStringList(
        'new_veh',
        (sp.getStringList('new_veh') ?? <String>[])
            .where((e) => !gone.contains(e))
            .toList(),
      );
    }
    await d.rawUpdate(
      'UPDATE visits SET synced = 1 WHERE synced = 0 AND updated_at <= ?',
      [upTo],
    );
    await d.rawUpdate(
      'UPDATE subs SET synced = 1 WHERE synced = 0 AND updated_at <= ?',
      [upTo],
    );
  }

  /// Join: scans or deletes not yet sent to the Host.
  Future<bool> hasUnsynced() async {
    final d = await _database;
    final r = await d.rawQuery('SELECT COUNT(*) FROM visits WHERE synced = 0');
    final sp = await SharedPreferences.getInstance();
    return (Sqflite.firstIntValue(r) ?? 0) > 0 ||
        (sp.getStringList('pending_del') ?? const <String>[]).isNotEmpty;
  }

  Future<Map<String, double>> subSalesInMonth(String ym) async {
    final d = await _database;
    final rows = await d.rawQuery(
      'SELECT day, SUM(amount) AS s FROM sub_sales WHERE day LIKE ? GROUP BY day',
      ['$ym-%'],
    );
    return {
      for (final r in rows) r['day'] as String: (r['s'] as num).toDouble(),
    };
  }

  /// Net advance money per day of month [ym]: top-ups minus balance used/cleared.
  Future<Map<String, double>> advInMonth(String ym) async {
    final d = await _database;
    final rows = await d.rawQuery(
      'SELECT day, SUM(amount) AS s FROM adv_sales WHERE day LIKE ? GROUP BY day',
      ['$ym-%'],
    );
    return {
      for (final r in rows) r['day'] as String: (r['s'] as num).toDouble(),
    };
  }

  /// Extra payments of month [ym], grouped per day, name and vehicle type.
  Future<List<Map<String, Object?>>> extrasInMonth(String ym) async {
    final d = await _database;
    return d.rawQuery(
      'SELECT day, name, vtype, COUNT(*) AS n, SUM(amount) AS s '
      'FROM extra_sales WHERE day LIKE ? GROUP BY day, name, vtype',
      ['$ym-%'],
    );
  }

  Future<int> subUntil(String plate) async {
    final d = await _database;
    final r = await d.query(
      'subs',
      where: 'plate = ?',
      whereArgs: [plate],
      limit: 1,
    );
    final u = r.isEmpty ? 0 : r.first['until'] as int;
    return u > _now() ? u : 0;
  }

  /// End of the latest subscription that already ran out (0 = none).
  Future<int> subEnded(String plate) async {
    final d = await _database;
    final alts = lookalikes(plate);
    final r = await d.query(
      'subs',
      where: 'plate IN (${_qs(alts.length)})',
      whereArgs: alts,
      orderBy: 'until DESC',
      limit: 1,
    );
    final u = r.isEmpty ? 0 : r.first['until'] as int;
    return u > 0 && u <= _now() ? u : 0;
  }

  Future<int> addSubscription(
    String plate,
    int n,
    String unit,
    double price, {
    String name = '',
  }) async {
    if (price > 0) {
      await (await _database).insert('sub_sales', {
        'plate': plate,
        'day': today(),
        'months': n,
        'amount': price,
      });
    }
    final d = await _database;
    final now = _now();
    final cur = await subUntil(plate);
    final b = DateTime.fromMillisecondsSinceEpoch(cur > 0 ? cur : now);
    final until =
        (unit == 'day'
                ? DateTime(b.year, b.month, b.day + n)
                : _addMonths(b, n))
            .millisecondsSinceEpoch;
    await d.insert('subs', {
      'plate': plate,
      'until': until,
      'name': name.isEmpty ? null : name,
      'updated_at': now,
      'synced': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    final rows = await d.rawQuery(
      'SELECT v.id, v.vehicle_id, v.due FROM visits v '
      'JOIN vehicles ve ON ve.id = v.vehicle_id '
      'WHERE ve.plate = ? AND v.day = ? AND v.paid_until = 0',
      [plate, today()],
    );
    for (final r in rows) {
      await d.update(
        'visits',
        {'paid_until': until, 'updated_at': now, 'synced': 0},
        where: 'id = ?',
        whereArgs: [r['id']],
      );
      await _owe(d, r['vehicle_id'] as int, -1, -(r['due'] as num).toDouble());
    }
    return until;
  }

  // ---------------- notes (kept 1 month, then deleted) ----------------

  /// Notes of [day], newest first. Notes older than 1 month are deleted here.
  Future<List<Map<String, Object?>>> notesOn(String day) async {
    final d = await _database;
    final n = DateTime.now();
    final cut = DateTime(
      n.year,
      n.month - 1,
      n.day,
      n.hour,
      n.minute,
    ).millisecondsSinceEpoch;
    await d.delete('notes', where: 'created_at < ?', whereArgs: [cut]);
    return d.query(
      'notes',
      where: 'day = ?',
      whereArgs: [day],
      orderBy: 'created_at DESC',
    );
  }

  Future<void> addNote(String day, String text) async {
    final d = await _database;
    await d.insert('notes', {'day': day, 'text': text, 'created_at': _now()});
  }

  Future<void> resolveNote(int id) async {
    final d = await _database;
    await d.update(
      'notes',
      {'resolved_at': _now()},
      where: 'id = ? AND resolved_at IS NULL',
      whereArgs: [id],
    );
  }

  /// Rewrite the amount of an already paid visit.
  Future<void> setAmount(int id, double amount) async {
    final d = await _database;
    await d.update(
      'visits',
      {'amount': amount, 'updated_at': _now(), 'synced': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---------------- custom daily expenses ----------------

  Future<List<Map<String, Object?>>> dayExpensesOn(String day) async {
    final d = await _database;
    return d.query(
      'day_expenses',
      where: 'day = ?',
      whereArgs: [day],
      orderBy: 'created_at',
    );
  }

  Future<List<Map<String, Object?>>> dayExpensesInMonth(String ym) async {
    final d = await _database;
    return d.query(
      'day_expenses',
      where: 'day LIKE ?',
      whereArgs: ['$ym-%'],
      orderBy: 'created_at',
    );
  }

  Future<void> addDayExpense(String day, String name, double amount) async {
    final d = await _database;
    await d.insert('day_expenses', {
      'day': day,
      'name': name,
      'amount': amount,
      'created_at': _now(),
    });
  }

  Future<void> deleteDayExpense(int id) async {
    final d = await _database;
    await d.delete('day_expenses', where: 'id = ?', whereArgs: [id]);
  }

  /// Only transfer the ten visible rows across the database channel. The two
  /// reads share a snapshot, so counters agree with the list during sync.
  Future<TodaySummary> todaySummary() async {
    await refreshDeletable();
    final d = await _database;
    final day = today();
    final batch = d.batch()
      ..rawQuery(
        '''SELECT COUNT(*) AS n,
          COUNT(CASE WHEN COALESCE(ve.vtype,'car')='car' THEN 1 END) AS cars,
          COUNT(CASE WHEN ve.vtype='motorcycle' THEN 1 END) AS motos,
          COUNT(CASE WHEN v.paid_until > ? THEN 1 END) AS paid,
          COALESCE(SUM(v.amount),0) AS amount
          FROM visits v JOIN vehicles ve ON ve.id=v.vehicle_id WHERE v.day=?''',
        [_now(), day],
      )
      ..rawQuery('$_sel WHERE v.day = ? ORDER BY v.id DESC LIMIT 10', [day]);
    final results = await batch.commit();
    final summary = (results.first as List).single as Map;
    return TodaySummary(
      count: summary['n'] as int,
      cars: summary['cars'] as int,
      motorcycles: summary['motos'] as int,
      paid: summary['paid'] as int,
      amount: (summary['amount'] as num).toDouble(),
      recent: (results.last as List)
          .cast<Map<String, Object?>>()
          .map(Visit.fromMap)
          .toList(),
    );
  }
}
