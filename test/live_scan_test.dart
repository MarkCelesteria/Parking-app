import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:parking_app/db.dart';
import 'package:parking_app/ocr.dart';
import 'package:parking_app/profile.dart';

typedef Decision = ({String plate, bool review, int elapsedMs});

// Deterministic timing replay. ML Kit latencies are inputs, not measurements.
Decision? replay(
  List<String?> plates, {
  int latency = 100,
  double confidence = .96,
  bool unmodified = true,
  bool known = false,
}) {
  final reads = LiveReads();
  var tick = 0;
  for (final p in plates) {
    while (!reads.takeFrame(tick)) {
      tick += 33;
    }
    final result = reads.observe(
      p,
      started: tick,
      finished: tick + latency,
      unmodified: unmodified,
      known: known,
      confidence: confidence,
    );
    if (result != null) return result;
    tick += ((latency + 32) ~/ 33) * 33;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'idle and stationary frames back off, then a new plate gets fast reads',
    () {
      for (final stationary in [false, true]) {
        final reads = LiveReads();
        var checks = 0;
        var previous = 0;
        for (var t = 0; t < 30000; t += 33) {
          if (!reads.takeFrame(t)) continue;
          checks++;
          previous = t;
          if (stationary) {
            reads.stationary(t);
          } else {
            reads.observe(
              null,
              started: t,
              finished: t + 45,
              known: false,
              unmodified: false,
            );
          }
        }
        expect(checks, lessThan(110));
        expect(reads.takeFrame(previous + 299), isFalse);
        final t = previous + 300;
        expect(reads.takeFrame(t), isTrue);
        expect(
          reads.observe(
            'ABC2345',
            started: t,
            finished: t + 45,
            known: false,
            unmodified: true,
            confidence: .96,
          ),
          isNull,
        );
        expect(reads.takeFrame(t + 65), isTrue);
        final choice = reads.observe(
          'ABC2345',
          started: t + 65,
          finished: t + 110,
          known: false,
          unmodified: true,
          confidence: .96,
        );
        expect(choice?.plate, 'ABC2345');
        expect(choice?.review, isFalse);
        // ignore: avoid_print
        print('30s at 30 fps (stationary=$stationary): $checks OCR calls');
      }
    },
  );

  test('fast path needs two clear frames, three for 7/1 or M/N/H/W', () {
    expect(replay(['ABC2345']), isNull);
    expect(replay(['ABC2345', 'ABC2345'])?.review, isFalse);
    expect(replay(['ABC2345', 'ABC2345'], unmodified: false), isNull);
    expect(replay(['ABC2345', 'ABC2345'], confidence: .82), isNull);
    for (final p in [
      'MAB2345',
      'NAB2345',
      'HAB2345',
      'WAB2345',
      'ABC1234',
      'ABC7234',
    ]) {
      expect(replay([p, p], known: true), isNull);
      expect(replay([p, p, p])?.plate, p);
      expect(replay([p, p, p], unmodified: false), isNull);
    }
  });

  test('a split, weak evidence or slow fallback goes to review', () {
    final split = replay(['NAB1234', 'MAB7234', 'HAB7234', 'MAB7234']);
    expect(split?.plate, 'MAB7234');
    expect(split?.review, isTrue);
    expect(replay(List.filled(4, 'MAB7234'), confidence: .42)?.review, isTrue);
    expect(replay(['MAB7234', 'MAB7234'], latency: 600)?.review, isTrue);
    expect(replay(['MAB7234'], latency: 2200), isNull);
    expect(replay(['ABC2345', 'DEF8888', 'ABC2345']), isNull);
    final reads = LiveReads();
    for (final t in [0, 1200]) {
      expect(
        reads.observe(
          'ABC2345',
          started: t,
          finished: t + 40,
          known: false,
          unmodified: true,
          confidence: 1,
        ),
        isNull,
      );
    }
  });

  test('simulated 30 fps timing from first usable frame including OCR', () {
    for (final ms in [50, 100, 250, 400, 600, 850]) {
      final clean = replay(List.filled(5, 'ABC2345'), latency: ms)!;
      final tricky = replay(List.filled(5, 'MAB7234'), latency: ms)!;
      final weak = replay(
        List.filled(5, 'MAB7234'),
        latency: ms,
        confidence: .50,
      )!;
      expect(clean.review, isFalse);
      expect(weak.review, isTrue);
      for (final choice in [clean, tricky, weak]) {
        expect(choice.elapsedMs, lessThan(2000), reason: '$ms ms per read');
      }
      // ignore: avoid_print
      print(
        'Simulated ML Kit ${ms}ms | clean ${clean.elapsedMs}ms | '
        'look-alike ${tricky.elapsedMs}ms (review=${tricky.review}) | weak ${weak.elapsedMs}ms',
      );
    }
  });

  test('a stationary plate stays suppressed while another car can proceed', () {
    final repeat = RepeatGuard()..remember('NAB1234', 'MAB7234', 0);
    expect(repeat.blocked('MAB7234', 200, 3000), isTrue);
    expect(repeat.blocked('NAB1234', 400, 3000), isTrue);
    expect(repeat.blocked('DEF8888', 420, 3000), isFalse);
    expect(repeat.blocked('HAB1234', 460, 3000), isTrue);
    expect(repeat.blocked('HAB1234', 960, 3000), isFalse);
    expect(repeat.blocked('MAB7234', 3500, 3000), isFalse);
  });

  test('large log preserves totals and only returns ten recent vehicles', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final tmp = await Directory.systemTemp.createTemp('parkit-scan-test-');
    await databaseFactory.setDatabasesPath(tmp.path);
    const profile = Profile(slot: 1, name: 'Test', options: {'simple': true});
    final db = AppDb.instance;
    await db.use(profile);
    addTearDown(() async {
      await db.dbBytes(profile.slot);
      await tmp.delete(recursive: true);
    });
    expect((await db.todaySummary()).count, 0);
    final sql = await openDatabase(path.join(tmp.path, profile.dbName));
    const n = 5000;
    await sql.rawInsert(
      '''WITH RECURSIVE seq(x) AS
      (SELECT 1 UNION ALL SELECT x+1 FROM seq WHERE x<$n)
      INSERT INTO vehicles(plate,vtype)
      SELECT printf('ZZZ%04d',x), CASE x%2 WHEN 0 THEN 'motorcycle' ELSE 'car' END FROM seq''',
    );
    await sql.rawInsert(
      '''INSERT INTO visits(vehicle_id,day,scan_at,amount,paid_until,updated_at)
      SELECT id,?,1,2.5,0,1 FROM vehicles''',
      [db.today()],
    );
    final known = await db.knownPlates();
    expect(known.length, n);
    final times = <int>[];
    for (var i = 0; i < 25; i++) {
      final plate = 'ABC${5300 + i}';
      final sw = Stopwatch()..start();
      final alts = PlateVotes().alternatives(plate, known);
      await db.savedReadings(plate, alts);
      final outcome = await db.scan(plate, exact: true);
      known.add(plate);
      final summary = await db.todaySummary();
      times.add(sw.elapsedMicroseconds);
      expect(outcome.newVehicle, isTrue);
      expect(summary.count, n + 1 + i);
      expect(summary.cars, 2500 + 1 + i);
      expect(summary.motorcycles, 2500);
      expect(summary.paid, 1 + i);
      expect(summary.amount, 12500.0);
      expect(summary.recent.length, 10);
      expect(summary.recent.first.plate, plate);
    }
    times.sort();
    // ignore: avoid_print
    print(
      'SQLite 5000 vehicles + 25 scans, lookup/write/summary, '
      'median ${times[12] / 1000}ms, p95 ${times[23] / 1000}ms',
    );
    expect((await db.scan('ABC5300', exact: true)).newVehicle, isFalse);
    expect((await db.todaySummary()).count, 5025);
    expect(
      await db.savedReadings('ABC5300', ['ZZZ0001']),
      containsAll(['ABC5300', 'ZZZ0001']),
    );
    await db.use(const Profile(slot: 2, name: 'Different'));
    expect((await db.todaySummary()).count, 0);
    expect(await db.savedReadings('ABC5300', ['ZZZ0001']), isEmpty);
    await db.dbBytes(2);
  });
}
