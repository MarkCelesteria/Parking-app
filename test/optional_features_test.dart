import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:parking_app/db.dart';
import 'package:parking_app/frame_quality.dart';
import 'package:parking_app/main.dart';
import 'package:parking_app/profile.dart';
import 'package:parking_app/settings.dart';
import 'package:parking_app/setup.dart';
import 'package:parking_app/sync.dart';
import 'package:parking_app/ui_scale.dart';
import 'package:parking_app/plate_review.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await DevicePrefs.load();
  });
  test('existing layout and profile behavior stay the default', () {
    expect(DevicePrefs.outdoor || DevicePrefs.guided, false);
    expect(DevicePrefs.favorite, 0);
    expect(starterOptions(Setup.custom), {
      'simple': true,
      'noDelete': true,
      'scanOnly': true,
      'noHistory': true,
    });
    expect(starterOptions(Setup.basic)['easy'], true);
    expect(starterOptions(Setup.business)['checkout'], true);
    expect(starterOptions(Setup.helpers)['ask'], true);
    final p = Profile(
      slot: 1,
      name: 'Gate',
      options: {
        'learn': true,
        'photo': true,
        'connection': true,
        'delta': true,
        'quickUndo': true,
      },
    );
    expect(helperOptions(p), {'connection': true, 'delta': true});
  });
  test(
    'motion, glare, dark, thermal backoff and paired NV21 color samples',
    () {
      final q = FrameQuality();
      final bytes = Uint8List(32 * 32);
      q.measure(bytes, 0, 32, 32, 32);
      expect(q.hint, FrameHint.dark);
      expect(q.shouldRead(0, candidate: false), true);
      expect(q.shouldRead(340, candidate: false), false);
      expect(q.shouldRead(340, candidate: true), true);
      q.warm = true;
      expect(q.shouldRead(420, candidate: true), false);
      bytes.fillRange(0, bytes.length, 245);
      q.measure(bytes, 0, 32, 32, 32);
      expect(q.hint, FrameHint.glare);
      expect(q.shouldRead(640, candidate: false), true);
      expect(q.reduce(620, 720, candidate: false), true);
      expect(q.reduce(620, 720, candidate: true), false);
      q.measure(Uint8List.fromList(List.filled(1024, 112)), 0, 32, 32, 32);
      expect(q.hint, FrameHint.steady);
      final a = Uint8List.fromList(List.generate(8 * 8 * 3 ~/ 2, (i) => i));
      final b = halfNv21(a, 8, 8);
      expect(b.length, 24);
      expect(b.sublist(16), [64, 65, 68, 69, 80, 81, 84, 85]);
    },
  );
  test(
    'undo, correction hints, pagination, extras and sizes stay in one profile',
    () async {
      final folder = await Directory.systemTemp.createTemp('parkit-220-');
      await databaseFactory.setDatabasesPath(folder.path);
      const p = Profile(
        slot: 1,
        name: 'Test',
        options: {
          'simple': true,
          'learn': true,
          'quickUndo': true,
          'photo': true,
        },
      );
      final db = AppDb.instance;
      await db.use(p);
      addTearDown(() async {
        await db.dbBytes(db.profile.slot);
        await folder.delete(recursive: true);
      });
      final first = await db.scan('MAB7234', exact: true);
      await db.storePhoto(first.visit.id, Uint8List(456));
      await db.rememberCorrection('NAB1234', 'MAB7234', 1);
      expect(await db.correctionFor('NAB1234'), 'MAB7234');
      expect((await profileSize(p)).photos, 456);
      expect(await db.undoScan(first, 2), false);
      expect(await db.undoScan(first, 1), true);
      expect((await profileSize(p)).photos, 0);
      expect(await db.correctionFor('NAB1234'), isNull);
      final kept = await db.scan('MAB7234', exact: true);
      final dup = await db.scan('MAB7234', exact: true);
      expect(await db.undoScan(dup, 1), false);
      final paid = await db.scan('ABC2345', exact: true);
      await db.setAmount(paid.visit.id, 75);
      expect(await db.undoScan(paid, 1), false);
      expect(await db.undoScan(kept, 1), false);
      final d = await db.store;
      await d.rawInsert(
        "INSERT INTO extra_sales (plate,day,vtype,name,amount) VALUES (?,?, 'car','Bag',10)",
        ['ABC2345', db.today()],
      );
      final rows = await db.syncExport(forJoin: true);
      expect(rows.firstWhere((e) => e['p'] == 'ABC2345')['x'], hasLength(1));
      expect(
        await db.syncExport(
          forJoin: true,
          since: DateTime.now().millisecondsSinceEpoch + 5000,
        ),
        isEmpty,
      );
      final page = await db.visitPage(day: db.today(), limit: 1);
      expect(page.total, 2);
      final more = await db.visitPage(
        day: db.today(),
        before: page.rows.last,
        limit: 1,
      );
      expect(more.rows.single.plate, 'MAB7234');
      expect(
        (await db.visitPage(
          day: db.today(),
          q: 'ABC',
          from: 0,
          to: 1439,
          color: '',
          type: 'car',
        )).total,
        1,
      );
      await db.use(
        const Profile(slot: 2, name: 'Other', options: {'learn': true}),
      );
      expect(await db.correctionFor('NAB1234'), isNull);
      expect((await db.visitPage(day: db.today())).total, 0);
    },
  );
  testWidgets(
    'guided creation only appears when selected and never starts scanning',
    (t) async {
      DevicePrefs.guided = true;
      await t.pumpWidget(const ParkingApp());
      await t.tap(find.text('Host'));
      await t.pumpAndSettle();
      await t.tap(find.text('New profile 1'));
      await t.pumpAndSettle();
      expect(find.text('Multiple attendants'), findsOneWidget);
      await t.tap(find.text('Parking business'));
      await t.pumpAndSettle();
      expect(find.text('Payment mode'), findsOneWidget);
      expect(find.text('Camera'), findsNothing);
    },
  );
  testWidgets('Filipino outdoor controls and favorite shortcut fit a phone', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await ProfileStore.save(const Profile(slot: 3, name: 'North Gate'));
    DevicePrefs.favorite = 3;
    DevicePrefs.filipino = true;
    DevicePrefs.outdoor = true;
    await t.pumpWidget(const ParkingApp());
    await t.pumpAndSettle();
    expect(find.text('Buksan · North Gate'), findsOneWidget);
    expect(find.text('Pangunahing telepono'), findsOneWidget);
    expect(find.text('Kamera'), findsNothing);
    await t.tap(find.byIcon(Icons.settings_outlined));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.search));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(TextField),
      ),
      'imbakan',
    );
    await t.pumpAndSettle();
    expect(find.text('Imbakan'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'auto size follows narrow windows and keyboard without losing the Save button',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
      t.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(() {
        UiScale.value.value = 1;
      });
      await t.pumpWidget(const ParkingApp());
      await t.pumpAndSettle();
      await t.tap(find.text('Host'));
      await t.pumpAndSettle();
      await t.tap(find.text('New profile 1'));
      await t.pumpAndSettle();
      final save = find.text('Save');
      for (final size in const [
        Size(280, 530),
        Size(320, 568),
        Size(360, 640),
        Size(390, 844),
        Size(640, 360),
      ]) {
        t.view.physicalSize = size;
        for (final mult in [1.0, 1.15]) {
          UiScale.value.value = mult;
          await t.pumpAndSettle();
          expect(save, findsOneWidget);
          final rect = t.getRect(save);
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
          final mq = MediaQuery.of(t.element(save));
          expect(
            mq.size.width * UiScale.fit(size.width, mult),
            closeTo(size.width, .01),
          );
          expect(t.takeException(), isNull);
        }
      }
      t.view.physicalSize = const Size(320, 568);
      UiScale.value.value = 1;
      await t.pumpAndSettle();
      await t.tap(find.byType(TextField).first);
      t.view.viewInsets = const FakeViewPadding(bottom: 270);
      await t.pumpAndSettle();
      expect(
        t.getRect(save).bottom,
        lessThan(298),
        reason: 'Save above keyboard',
      );
      t.view.physicalSize = const Size(640, 360);
      t.view.viewInsets = const FakeViewPadding(bottom: 205);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.getRect(find.byType(TextField).first).top, lessThan(155));
      FocusManager.instance.primaryFocus?.unfocus();
      t.view.physicalSize = const Size(320, 568);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      final c = t.element(save);
      reviewPlate(c, 'MAB7234', ['MAB7234', 'NAB1234']);
      await t.pumpAndSettle();
      await t.tap(find.text('Type instead'));
      await t.pumpAndSettle();
      t.view.viewInsets = const FakeViewPadding(bottom: 270);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Use MAB7234'));
      await t.pumpAndSettle();
      expect(t.getRect(find.text('Use MAB7234')).bottom, lessThan(298));
      expect(t.takeException(), isNull);
    },
  );
  group('paid profile', () {
    const p = Profile(
      slot: 1,
      name: 'South entrance with a very long name',
      price: 30,
      options: {'checkout': true, 'audit': true},
    );
    final db = AppDb.instance;
    late Directory folder;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('parkit-layout-');
      await databaseFactory.setDatabasesPath(folder.path);
      await db.use(p);
      await db.scan('MAB7234', exact: true);
    });
    tearDown(() async {
      await db.dbBytes(p.slot);
      await folder.delete(recursive: true);
    });
    testWidgets('record filters fit narrow and short screens', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(280, 530);
      t.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      UiScale.value.value = 1.15;
      addTearDown(() {
        UiScale.value.value = 1;
      });
      DevicePrefs.filipino = true;
      await t.pumpWidget(const ParkingApp());
      await t.pumpAndSettle();
      openHome(t.element(find.byType(Scaffold).first), p);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final all = find.text('Lahat ng tala');
      await t.ensureVisible(all);
      await t.pumpAndSettle();
      await t.tap(all);
      await t.pumpAndSettle();
      expect(find.textContaining('Lahat ng tala ('), findsOneWidget);
      expect(t.takeException(), isNull);
      t.view.physicalSize = const Size(568, 320);
      await t.pumpAndSettle();
      await t.ensureVisible(find.byType(TextField).first);
      await t.pumpAndSettle();
      await t.tap(find.byType(TextField).first);
      t.view.viewInsets = const FakeViewPadding(bottom: 170);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.getRect(find.byType(TextField).first).top, lessThan(150));
      await t.pumpWidget(const SizedBox.shrink());
      // Advance the test clock past the deferred Host shutdown.
      await t.pump(const Duration(milliseconds: 1));
    });
  });
  testWidgets('search and toggle keep unrelated settings unchanged', (t) async {
    final values = <String, dynamic>{'confirm': true};
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OptionsEditor(options: values, simple: true),
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField).first, 'undo');
    await t.pumpAndSettle();
    expect(find.text('Quick undo'), findsOneWidget);
    await t.tap(find.text('Quick undo'));
    await t.pumpAndSettle();
    expect(values, {'confirm': true, 'quickUndo': true});
  });
}
