import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parking_app/main.dart';
import 'package:parking_app/db.dart';
import 'package:parking_app/profile.dart';
import 'package:parking_app/plate.dart';
import 'package:parking_app/ocr.dart';
import 'package:parking_app/operations.dart';
import 'package:parking_app/sync.dart';
import 'package:parking_app/plate_review.dart';
import 'package:parking_app/practice.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = AppDb.instance;
  const log = Profile(slot: 1, name: 'Garage', options: {'simple': true});
  const paid = Profile(
    slot: 2,
    name: 'Car park',
    price: 30,
    options: {
      'checkout': true,
      'audit': true,
      'scanOnly': true,
      'noDelete': true,
      'noHistory': true,
      'qr': 'private',
    },
  );
  late Directory temp;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('parkit-test-');
    await databaseFactory.setDatabasesPath(temp.path);
  });
  tearDownAll(() async {
    await db.dbBytes(db.profile.slot);
    await temp.delete(recursive: true);
  });
  test('legacy profiles, helper settings and privacy', () {
    expect(Profile.fromJson(paid.toJson()..remove('options')).canPay, isTrue);
    expect(
      Profile.fromJson(jsonDecode(jsonEncode(log.toJson()))).simple,
      isTrue,
    );
    final join = Profile.fromJson({
      ...paid.toJson(),
      'slot': 0,
      'options': helperOptions(paid),
    });
    expect(join.canPay, isFalse);
    expect(join.canBrowse, isFalse);
    expect(join.canRemove, isFalse);
    expect(join.options.containsKey('qr'), isFalse);
  });
  test('layout and confusable letters/digits', () {
    expect(matchPlate('ABC12O4'), 'ABC1204');
    expect(matchPlate('ABC1B2T'), 'ABC1827');
    expect(vehicleTypeOf('123MNH'), 'motorcycle');
    for (final pair in [
      '71',
      '17',
      'MN',
      'NM',
      'MH',
      'HM',
      'WN',
      'O0',
      'B8',
      '5S',
      '6G',
      '2Z',
    ]) {
      expect(
        closeReading('AB${pair[0]}1234', 'AB${pair[1]}1234'),
        isTrue,
        reason: pair,
      );
    }
    expect(savedSuggestions('NAB1234', {'MAB7234', 'XYZ1234', 'HAB1234'}), [
      'HAB1234',
      'MAB7234',
    ]);
    expect(closeReading('AAA1111', 'BBB7777'), isFalse);
  });
  test('unrelated frames never form a guess and a split requires review', () {
    final votes = PlateVotes();
    for (final p in [
      'ABC1234',
      'DEF8811',
      'GHI7214',
      'XYZ9876',
      'QAB1234',
      'MAB7234',
    ]) {
      expect(votes.add(p), isNull);
    }
    votes.clear();
    String? found;
    for (final p in [
      'NAB1234',
      'HAB7234',
      'MAB7234',
      'MAB7234',
      'MAB7234',
      'MAB7234',
    ]) {
      found = votes.add(p);
    }
    expect(found, 'MAB7234');
    expect(votes.split, isTrue);
    expect(votes.alternatives(found!, {}), contains('NAB1234'));
  });
  test('contrast boost preserves chroma', () {
    final frame = Uint8List.fromList([
      for (var i = 0; i < 100; i++) 60 + i,
      128,
      127,
    ]);
    enhanceLuma(frame, 100);
    expect(frame[0], lessThan(60));
    expect(frame[99], greaterThan(159));
    expect(frame.sublist(100), [128, 127]);
  });
  test('hourly grace, cap, discounts and section limits', () {
    const p = Profile(
      slot: 3,
      name: 'Test',
      mode: PayMode.hours,
      price: 50,
      options: {'grace': 10, 'cap': 100},
    );
    expect(p.feeBetween('car', 0, 600000), 0);
    expect(p.feeBetween('car', 0, 600001), 50);
    expect(p.feeBetween('car', 0, 12000000), 100);
    expect(discounted(1000, 1500, true), 850);
    expect(discounted(1000, 350, false), 650);
    expect(cents('NaN'), isNull);
    expect(parkingSpaces('A:2, Motor:1'), ['A1', 'A2', 'MOTOR1']);
  });
  test('distinct profiles, exact lookalikes and atomic checkout', () async {
    await db.use(log);
    final a = await db.scan('MAB7234', exact: true);
    expect((await db.scan('MAB7234', exact: true)).isNew, isFalse);
    await db.scan('NAB1234', exact: true);
    expect((await db.allVisits()).length, 2);
    expect((await db.pay(a.visit)).amount, 0);
    await db.use(paid);
    expect(await db.allVisits(), isEmpty);
    final v = (await db.scan('MAB7234', exact: true)).visit;
    final saved = await db.pay(v, method: 'GCash');
    expect(saved.amount, 30);
    await db.pay(v);
    final ledger = await (await db.store).query('ledger');
    expect(ledger.single['method'], 'GCash');
    expect(ledger.single['cents'], 3000);
    expect((await (await db.store).query('activity')).length, 1);
    expect(
      utf8.decode(exportVisits([saved], true, false)),
      isNot(contains('Amount')),
    );
    expect(exportVisits([saved], false, true).take(2), [80, 75]);
  });
  test('host enforces scan only on incoming data', () async {
    await db.use(paid);
    await db.syncApply([
      {
        'p': 'ABC1742',
        'd': db.today(),
        'vt': 'car',
        'c': null,
        'ls': 100,
        's': 100,
        'pa': 101,
        'pu': 9999999999999,
        'a': 600,
        'du': 0,
        'x': [],
      },
    ], fromHost: false);
    final v = (await db.visitsOn(db.today(), q: 'ABC1742')).single;
    expect(v.amount, 0);
    expect(v.paidAt, isNull);
    expect(v.due, 30);
  });
  test('v14 upgrade keeps visits and adds optional tables', () async {
    await db.use(log);
    final d = await db.store;
    await d.execute('DROP TABLE photos');
    await d.setVersion(14);
    await db.dbBytes(log.slot);
    expect((await db.allVisits()).length, 2);
    expect(await (await db.store).query('photos'), isEmpty);
  });
  testWidgets('Host requires profile and no activation', (t) async {
    await t.pumpWidget(const ParkingApp());
    expect(find.text('License'), findsNothing);
    expect(find.text('Save'), findsNothing);
    await t.tap(find.text('Host'));
    await t.pumpAndSettle();
    expect(find.text('Choose a profile'), findsOneWidget);
    await t.tap(find.text('New profile 1'));
    await t.pumpAndSettle();
    expect(find.text('Vehicle log only'), findsOneWidget);
    expect(find.text('Payment mode'), findsNothing);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect((await ProfileStore.load(1))!.simple, isTrue);
  });
  testWidgets('tap to fix N to M and 1 to 7', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PlateReview(
            initial: 'NAB1234',
            candidates: ['NAB1234'],
            saved: {},
          ),
        ),
      ),
    );
    for (final c in ['N', 'M', '1', '7']) {
      await t.tap(find.text(c));
      await t.pumpAndSettle();
    }
    expect(find.text('Use MAB7234'), findsOneWidget);
  });
  testWidgets('practice requires a named profile', (t) async {
    await t.pumpWidget(const MaterialApp(home: PracticePage(profile: log)));
    expect(find.text('Practice · Garage'), findsOneWidget);
    expect(find.text('Check reading'), findsOneWidget);
  });
}
