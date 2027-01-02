import 'settings.dart' show tr;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'profile.dart';

const _serviceId = 'com.example.parking_app.sync';
const _strategy = Strategy.P2P_STAR; // 1 Host <-> many Joins
const _batch = 60; // records per message (each message must stay under 32 KB)

/// A Host seen during discovery.
class HostInfo {
  final String endpointId; // changes on every discovery
  final String name; // profile name
  final String key; // deviceId|slot, stays the same
  const HostInfo(this.endpointId, this.name, this.key);
}

HostInfo? _parseHost(String endpointId, String nick) {
  final p = nick.split('|');
  if (p.length < 3) return null;
  return HostInfo(
    endpointId,
    p.sublist(0, p.length - 2).join('|'),
    '${p[p.length - 2]}|${p.last}',
  );
}

/// Host: a Join that synced but has not pressed End sync yet.
class OpenJoin {
  final String id, name, since; // since = first day seen open
  final int last; // ms of the last finished sync (0 = unknown)
  const OpenJoin(this.id, this.name, this.since, [this.last = 0]);
  String encode() => '$id|$since|$last|$name';
  static OpenJoin? parse(String s) {
    final p = s.split('|');
    if (p.length < 3) return null;
    final n = p.length >= 4 ? int.tryParse(p[2]) : null;
    if (n != null) return OpenJoin(p[0], p.sublist(3).join('|'), p[1], n);
    return OpenJoin(p[0], p.sublist(2).join('|'), p[1]); // old saved format
  }
}

class _Session {
  final bool host;
  _Session(this.host);
  final rows = <dynamic>[];
  int got = 0; // rows messages received
  int? expect; // rows messages the peer says it sent
  List<dynamic> dels = [];
  Map<String, dynamic>? cfg;
  int hostNow = 0;
  int exportAt = 0;
  List<String> sentDels = [];
  String peerName = '';
  String hostKey = '';
  bool exit = false; // Join: final sync (End sync)
  bool full = false; // Join: day changed since last sync, exchange everything
  String peerId = ''; // Host: the Join's device id
  Completer<bool>? done;
  bool finished = false;
}

Map<String, dynamic> helperOptions(Profile p) => {
  for (final k in [
    'simple',
    'noEdit',
    'noHistory',
    'noDelete',
    'noPrices',
    'scanOnly',
    'manualSync',
    'boost',
    'confirm',
    'zoom',
    'confidence',
    'cooldown',
    'continuous',
    'voice',
    'autoLight',
    'connection',
    'delta',
    'duplicate',
    'guidance',
    'adaptive',
    'grace',
    'cap',
  ])
    if (p.options.containsKey(k)) k: p.options[k],
};

class SyncService {
  SyncService._();
  static final SyncService instance = SyncService._();

  final status = ValueNotifier<String>('');
  final hostOn = ValueNotifier<bool>(false);
  final connected = ValueNotifier<int>(0);
  final syncing = ValueNotifier<bool>(false);
  final _connected = <String>{};
  void _connection(String id, bool active) {
    if (active) {
      _connected.add(id);
    } else {
      _connected.remove(id);
    }
    connected.value = _connected.length;
  }

  final changes = ValueNotifier<int>(0); // bumps when a peer's data arrived
  final log = ValueNotifier<List<String>>([]);

  final openJoins = ValueNotifier<List<OpenJoin>>([]);
  int _hostSlot = 0;
  String get _openKey => 'open_joins_$_hostSlot';

  Future<void> loadOpen(int slot) async {
    _hostSlot = slot;
    final sp = await SharedPreferences.getInstance();
    openJoins.value = [
      for (final e in sp.getStringList(_openKey) ?? <String>[])
        if (OpenJoin.parse(e) != null) OpenJoin.parse(e)!,
    ];
  }

  Future<void> _saveOpen(List<OpenJoin> l) async {
    openJoins.value = l;
    await (await SharedPreferences.getInstance()).setStringList(_openKey, [
      for (final j in l) j.encode(),
    ]);
  }

  String get _approved => 'approved_joins_$_hostSlot';
  Future<void> forgetOpen(String id) async {
    await stopHost();
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(
      _approved,
      [...?sp.getStringList(_approved)]..remove(id),
    );
    await _saveOpen(openJoins.value.where((j) => j.id != id).toList());
  }

  Future<void> _trackJoin(_Session s) async {
    final old = openJoins.value.where((j) => j.id == s.peerId).firstOrNull;
    final l = openJoins.value.where((j) => j.id != s.peerId).toList();
    if (!s.exit) {
      l.add(
        OpenJoin(
          s.peerId,
          s.peerName,
          old?.since ?? AppDb.instance.today(),
          DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    await _saveOpen(l);
  }

  /// Set by the Host screen: asks the user to allow a new Join device.
  Future<bool> Function(String joinName)? askAccept;

  final _sessions = <String, _Session>{};

  void _log(String s) {
    status.value = s;
    log.value = [s, ...log.value].take(20).toList();
  }

  Future<bool> _perms() async {
    final r = await [
      Permission.location,
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.nearbyWifiDevices,
    ].request();
    if (r[Permission.location] != PermissionStatus.granted) {
      _log(
        tr('Allow the Location permission', 'Payagan ang paggamit ng lokasyon'),
      );
      return false;
    }
    if (!await Permission.location.serviceStatus.isEnabled) {
      _log(
        tr(
          'Turn on Location (GPS) and try again',
          'Buksan ang Lokasyon (GPS) at subukan muli',
        ),
      );
      return false;
    }
    return true;
  }

  Future<String> devId() async {
    final sp = await SharedPreferences.getInstance();
    var id = sp.getString('dev_id');
    if (id == null) {
      final r = Random.secure();
      id =
          '${r.nextInt(1 << 30).toRadixString(36)}'
          '${r.nextInt(1 << 30).toRadixString(36)}';
      await sp.setString('dev_id', id);
    }
    return id;
  }

  Future<void> _send(String id, Map<String, Object?> m) => Nearby()
      .sendBytesPayload(id, Uint8List.fromList(utf8.encode(jsonEncode(m))));

  List<List<Object?>> _chunks(List<Map<String, Object?>> recs) => [
    for (var i = 0; i < recs.length; i += _batch)
      recs.sublist(i, min(i + _batch, recs.length)),
  ];

  // ------------------------------------------------------------- Host

  Future<bool> startHost(Profile p) async {
    if (hostOn.value) return true;
    if (!await _perms()) return false;
    await loadOpen(p.slot);
    final nick = '${p.name.replaceAll('|', ' ')}|${await devId()}|${p.slot}';
    try {
      try {
        await Nearby().stopAdvertising();
      } catch (_) {}
      final ok = await Nearby().startAdvertising(
        nick,
        _strategy,
        onConnectionInitiated: _hostInitiated,
        onConnectionResult: (id, st) {
          _connection(id, st == Status.CONNECTED);
          if (st != Status.CONNECTED) _sessions.remove(id);
        },
        onDisconnected: (id) {
          _sessions.remove(id);
          _connection(id, false);
        },
        serviceId: _serviceId,
      );
      hostOn.value = ok;
      _log(
        ok
            ? tr(
                'Syncing: visible to nearby Join devices',
                'Nakikita ng mga teleponong malapit',
              )
            : tr('Could not start syncing', 'Hindi masimulan ang sync'),
      );
      return ok;
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
      return false;
    }
  }

  Future<void> stopHost() async {
    await Future<void>.delayed(Duration.zero); // safe to call from dispose()
    if (!hostOn.value) return;
    hostOn.value = false;
    _sessions.clear();
    _connected.clear();
    connected.value = 0;
    try {
      await Nearby().stopAdvertising();
      await Nearby().stopAllEndpoints();
    } catch (_) {}
    _log(tr('Syncing stopped', 'Itinigil ang sync'));
  }

  Future<void> _hostInitiated(String id, ConnectionInfo info) async {
    final parts = info.endpointName.split('|');
    final joinId = parts.last;
    final joinName = parts.first;
    final sp = await SharedPreferences.getInstance();
    final p = AppDb.instance.profile;
    final slot = p.slot;
    final limit = p.number('limit');
    bool atLimit() {
      final active = {
        for (final j in openJoins.value) j.id,
        for (final s in _sessions.values)
          if (s.host) s.peerId,
      };
      return limit > 0 && !active.contains(joinId) && active.length >= limit;
    }

    if (!hostOn.value ||
        p.isJoin ||
        atLimit() ||
        parts.length != 2 ||
        joinId.isEmpty) {
      await Nearby().rejectConnection(id);
      return;
    }
    final known = [...?sp.getStringList(_approved)];
    var ok = !p.on('ask') && known.contains(joinId);
    if (!ok) {
      ok = await (askAccept?.call(joinName) ?? Future.value(false));
      if (ok && !p.on('ask') && slot == _hostSlot)
        await sp.setStringList(_approved, [...known, joinId]);
    }
    if (!ok ||
        atLimit() ||
        !hostOn.value ||
        slot != AppDb.instance.profile.slot) {
      await Nearby().rejectConnection(id);
      return;
    }
    _sessions[id] = _Session(true)
      ..peerName = joinName
      ..peerId = joinId;
    await Nearby().acceptConnection(
      id,
      onPayLoadRecieved: (eid, p) => _onPayload(eid, p),
      onPayloadTransferUpdate: (_, __) {},
    );
  }

  /// Host: the Join said hello -> send settings + data.
  Future<void> _hostSend(String id, int since, bool full) async {
    try {
      final db = AppDb.instance;
      final now = DateTime.now().millisecondsSinceEpoch; // before exporting
      // If the Host clock has moved backwards, reconcile before saving a
      // fresh checkpoint. A normal exchange only sends changed records.
      final recs = await db.syncExport(
        forJoin: true,
        since: since,
        all: full || since > now,
      );
      final cfg = db.profile.toJson();
      final profile = db.profile;
      cfg['options'] = helperOptions(profile);
      if (profile.on('noPrices')) {
        cfg.addAll({
          'price': 0.0,
          'typePrices': {},
          'rates': [],
          'typeRates': {},
          'nightRates': {},
          'extras': [],
          'sections': [],
          'sectionPricing': false,
          'extraPay': false,
          'customPay': false,
          'advance': false,
        });
        for (final row in recs) {
          if (row['sub'] != true) row.addAll({'a': 0.0, 'du': 0.0, 'x': []});
        }
      }
      for (final k in [
        'expenses',
        'revenue',
        'pctAfterFixed',
        'keepMonths',
        'subPlans',
      ]) {
        cfg.remove(k); // the Join never gets money/expense settings
      }
      await _send(id, {'t': 'cfg', 'p': cfg});
      final ch = _chunks(recs);
      for (final c in ch) {
        await _send(id, {'t': 'rows', 'r': c});
      }
      await _send(id, {'t': 'hostdone', 'n': ch.length, 'now': now});
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
    }
  }

  /// Host: everything from the Join arrived -> merge it.
  Future<void> _hostTry(String id, _Session s) async {
    if (s.finished || s.expect == null || s.got < s.expect!) return;
    s.finished = true;
    try {
      final db = AppDb.instance;
      await db.syncApply(s.rows, fromHost: false);
      if (!db.profile.on('noDelete')) await db.syncDeletes(s.dels);
      if (s.rows.isNotEmpty || s.dels.isNotEmpty)
        await db.audit(
          'Helper sync · ${s.rows.length} records',
          actor: s.peerName,
        );
      await _trackJoin(s);
      await _send(id, {'t': 'ack'});
      changes.value++;
      _log(tr('Synced with ${s.peerName}', 'Nai-sync sa ${s.peerName}'));
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
    }
  }

  // ------------------------------------------------------------- Join

  /// Join: everything from the Host arrived -> merge it, then send ours.
  Future<void> _joinTry(String id, _Session s) async {
    if (s.finished || s.expect == null || s.got < s.expect! || s.cfg == null) {
      return;
    }
    s.finished = true;
    try {
      final sp = await SharedPreferences.getInstance();
      final db = AppDb.instance;
      final prof = Profile.fromJson({...s.cfg!, 'slot': 0});
      await ProfileStore.save(prof);
      await db.use(prof);
      if (prof.on('manualSync')) stopAuto();
      s.sentDels = [...?sp.getStringList('pending_del')];
      await db.syncApply(s.rows, fromHost: true);
      await db.syncDeletes(
        s.sentDels,
      ); // keep our deletes if the Host re-sent them
      s.exportAt = DateTime.now().millisecondsSinceEpoch;
      final mine = await db.syncExport(forJoin: false, all: s.full);
      final ch = _chunks(mine);
      for (final c in ch) {
        await _send(id, {'t': 'rows', 'r': c});
      }
      await _send(id, {
        't': 'joindone',
        'n': ch.length,
        'dels': s.sentDels,
        'exit': s.exit,
      });
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
      if (s.done?.isCompleted == false) s.done!.complete(false);
    }
  }

  Future<void> _joinAck(_Session s) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await AppDb.instance.syncMarkSent(s.exportAt);
      final left = [...?sp.getStringList('pending_del')]
        ..removeWhere(s.sentDels.contains);
      await sp.setStringList('pending_del', left);
      await sp.setInt('since_${s.hostKey}', s.hostNow);
      await sp.setString('last_day_${s.hostKey}', AppDb.instance.today());
      changes.value++;
      if (s.done?.isCompleted == false) s.done!.complete(true);
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
      if (s.done?.isCompleted == false) s.done!.complete(false);
    }
  }

  void _onPayload(String id, Payload p) {
    final s = _sessions[id];
    final b = p.bytes;
    if (s == null || p.type != PayloadType.BYTES || b == null) return;
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(utf8.decode(b)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (s.host && !{'hello', 'rows', 'joindone'}.contains(m['t'])) return;
    if (!s.host && !{'cfg', 'rows', 'hostdone', 'ack'}.contains(m['t'])) return;
    switch (m['t']) {
      case 'hello':
        _hostSend(id, (m['since'] as int?) ?? 0, m['full'] == true);
        break;
      case 'cfg':
        s.cfg = m['p'] as Map<String, dynamic>;
        _joinTry(id, s);
        break;
      case 'rows':
        s.rows.addAll(m['r'] as List);
        s.got++;
        if (s.host) {
          _hostTry(id, s);
        } else {
          _joinTry(id, s);
        }
        break;
      case 'hostdone':
        s.expect = m['n'] as int;
        s.hostNow = m['now'] as int;
        _joinTry(id, s);
        break;
      case 'joindone':
        s.expect = m['n'] as int;
        s.exit = m['exit'] == true;
        s.dels = (m['dels'] as List?) ?? [];
        _hostTry(id, s);
        break;
      case 'ack':
        _joinAck(s);
        break;
    }
  }

  /// Connect to [h] and sync. Returns true when both directions finished.
  Future<bool> joinSync(HostInfo h, {bool exit = false}) async {
    if (!await _perms()) return false;
    final sp = await SharedPreferences.getInstance();
    final id = await devId();
    final paired = sp.getString('paired_host');
    if (paired != null && paired != h.key) {
      // a different Host/profile than before: start from a clean Join database
      await AppDb.instance.wipe(0);
      await sp.remove('pending_del');
    }
    await AppDb.instance.use(await ProfileStore.load(0) ?? Profile.join());
    final since = paired == h.key ? (sp.getInt('since_${h.key}') ?? 0) : 0;
    final lastDay = sp.getString('last_day_${h.key}');
    final delta = AppDb.instance.profile.on('delta') && since > 0;
    final s = _Session(false)
      ..hostKey = h.key
      ..peerName = h.name
      ..exit = exit
      ..full =
          !delta &&
          paired == h.key &&
          lastDay != null &&
          lastDay != AppDb.instance.today()
      ..done = Completer<bool>();
    final user = (sp.getString('join_user') ?? 'Join').replaceAll('|', ' ');
    final nick = '$user|$id';
    try {
      await Nearby().requestConnection(
        nick,
        h.endpointId,
        onConnectionInitiated: (eid, info) async {
          _sessions[eid] = s;
          await Nearby().acceptConnection(
            eid,
            onPayLoadRecieved: (e, p) => _onPayload(e, p),
            onPayloadTransferUpdate: (_, __) {},
          );
        },
        onConnectionResult: (eid, st) {
          _connection(eid, st == Status.CONNECTED);
          if (st == Status.CONNECTED) {
            _send(eid, {'t': 'hello', 'since': since, 'full': s.full});
          } else if (s.done?.isCompleted == false) {
            s.done!.complete(false);
          }
        },
        onDisconnected: (eid) {
          _connection(eid, false);
          if (s.done?.isCompleted == false) s.done!.complete(false);
        },
      );
    } catch (e) {
      _log(tr('Could not connect: $e', 'Hindi makakonekta · $e'));
      return false;
    }
    final ok = await s.done!.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () => false,
    );
    _sessions.remove(h.endpointId);
    _connection(h.endpointId, false);
    try {
      await Nearby().disconnectFromEndpoint(h.endpointId);
    } catch (_) {}
    if (ok) {
      await sp.setString('paired_host', h.key);
      await sp.setString('paired_name', h.name);
      _log(tr('Synced with ${h.name}', 'Nai-sync sa ${h.name}'));
    } else {
      _log(
        tr(
          'Sync failed, try again',
          'Hindi nagtagumpay ang sync. Subukan muli.',
        ),
      );
    }
    return ok;
  }

  /// Join screen: list nearby Hosts that are syncing.
  Future<void> discover(void Function(List<HostInfo>) onHosts) async {
    if (!await _perms()) return;
    final found = <String, HostInfo>{};
    try {
      await Nearby().stopDiscovery();
    } catch (_) {}
    try {
      await Nearby().startDiscovery(
        'Join',
        _strategy,
        onEndpointFound: (id, name, sid) {
          final h = _parseHost(id, name);
          if (h == null) return;
          found[id] = h;
          onHosts(found.values.toList());
        },
        onEndpointLost: (id) {
          found.remove(id);
          onHosts(found.values.toList());
        },
        serviceId: _serviceId,
      );
    } catch (e) {
      _log(tr('Search error: $e', 'Hindi makapaghanap · $e'));
    }
  }

  Future<void> stopDiscover() async {
    try {
      await Nearby().stopDiscovery();
    } catch (_) {}
  }

  // ------------------------------------------------------- auto sync

  /// Join: final sync (Host must be reachable), then forget the Host and wipe this phone's copy.
  Future<bool> endSync() async {
    if (!await syncNow(exit: true)) return false;
    stopAuto();
    final sp = await SharedPreferences.getInstance();
    final key = sp.getString('paired_host');
    await AppDb.instance.wipe(0);
    await ProfileStore.delete(0);
    for (final k in [
      'paired_host',
      'paired_name',
      'pending_del',
      'since_$key',
      'last_day_$key',
    ]) {
      await sp.remove(k);
    }
    return true;
  }

  Timer? _auto, _first;
  bool _busy = false;

  /// While the Join screen is open: look for the paired Host every minute.
  void startAuto() {
    _auto?.cancel();
    _first?.cancel();
    if (AppDb.instance.profile.on('manualSync')) {
      _auto = null;
      return;
    }
    _auto = Timer.periodic(const Duration(seconds: 60), (_) => syncNow());
    _first = Timer(const Duration(seconds: 15), () {
      if (_auto != null) syncNow();
    });
  }

  /// A scan just happened: wait a full minute before the next auto sync.
  void resetAuto() {
    if (_auto == null) return;
    _auto!.cancel();
    _first?.cancel();
    _auto = Timer.periodic(const Duration(seconds: 60), (_) => syncNow());
  }

  void stopAuto() {
    _auto?.cancel();
    _first?.cancel();
    _auto = null;
  }

  /// Look for the paired Host for a few seconds; sync if it is nearby.
  Future<bool> syncNow({bool exit = false}) async {
    final sp = await SharedPreferences.getInstance();
    final key = sp.getString('paired_host');
    if (key == null || _busy) return false;
    _busy = true;
    syncing.value = true;
    try {
      if (!await _perms()) return false;
      final found = Completer<HostInfo?>();
      try {
        await Nearby().stopDiscovery();
      } catch (_) {}
      await Nearby().startDiscovery(
        'Join',
        _strategy,
        onEndpointFound: (id, name, sid) {
          final h = _parseHost(id, name);
          if (h != null && h.key == key && !found.isCompleted) {
            found.complete(h);
          }
        },
        onEndpointLost: (_) {},
        serviceId: _serviceId,
      );
      final h = await found.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => null,
      );
      await Nearby().stopDiscovery();
      if (h == null) {
        _log(tr('Host not nearby', 'Wala sa malapit ang Host'));
        return false;
      }
      return await joinSync(h, exit: exit);
    } catch (e) {
      _log(tr('Sync error: $e', 'Nagkaproblema sa sync · $e'));
      return false;
    } finally {
      _busy = false;
      syncing.value = false;
    }
  }
}

String _when(int ms) {
  String two(int n) => n.toString().padLeft(2, '0');
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final day = '${t.year}-${two(t.month)}-${two(t.day)}';
  final hm = '${two(t.hour)}:${two(t.minute)}';
  return day == AppDb.instance.today() ? 'today $hm' : '$day $hm';
}

/// Host: opened from the sync icon. Syncing stays on until you press Stop.
class HostSyncPage extends StatefulWidget {
  final Profile profile;
  const HostSyncPage({super.key, required this.profile});

  @override
  State<HostSyncPage> createState() => _HostSyncPageState();
}

class _HostSyncPageState extends State<HostSyncPage> {
  @override
  Widget build(BuildContext context) {
    final s = SyncService.instance;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Sync', 'I-sync'))),
      body: ValueListenableBuilder<bool>(
        valueListenable: s.hostOn,
        builder: (_, on, __) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Icon(
              on ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
              size: 64,
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                on
                    ? tr(
                        'Visible as "${widget.profile.name}"',
                        'Nakikita bilang "${widget.profile.name}"',
                      )
                    : tr('Not syncing', 'Nakahinto ang sync'),
                style: const TextStyle(fontSize: 18),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                tr(
                  'On the other phone: Join, then tap this profile.',
                  'Sa kabilang telepono, piliin ang Sumali at pindutin ang profile na ito.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => on ? s.stopHost() : s.startHost(widget.profile),
              child: Text(
                on
                    ? tr('Stop syncing', 'Itigil ang sync')
                    : tr('Start syncing', 'Simulan ang sync'),
              ),
            ),
            ListTile(
              title: Text(tr('Join settings', 'Mga setting ng pagsali')),
              subtitle: Text(
                '${widget.profile.on("scanOnly") || widget.profile.on("noPrices") || widget.profile.simple ? tr('Scan only', 'Pag-scan lang') : tr('Scan and collect', 'Mag-scan at maningil')} · ${widget.profile.on("ask") ? tr('Always ask', 'Laging magtanong') : tr('Remember devices', 'Tandaan ang telepono')}\n${tr("Edit this profile to change helper controls.", "Baguhin ang profile para sa mga setting ng kasama.")}',
              ),
            ),
            TextButton(
              onPressed: () async {
                await s.stopHost();
                await (await SharedPreferences.getInstance()).remove(
                  s._approved,
                );
                s._log(
                  tr(
                    'All approvals cleared. Restart sync to approve devices.',
                    'Binawi lahat ng pahintulot. Simulang muli ang sync para mag-apruba.',
                  ),
                );
              },
              child: Text(
                tr(
                  'Stop and clear all approvals',
                  'Ihinto at bawiin lahat ng pahintulot',
                ),
              ),
            ),
            ValueListenableBuilder<List<OpenJoin>>(
              valueListenable: s.openJoins,
              builder: (_, l, __) => Column(
                children: [
                  for (final j in l)
                    ListTile(
                      leading: const Icon(Icons.warning_amber),
                      title: Text(
                        tr(
                          "${j.name} hasn't exited the sync yet",
                          "Hindi pa tinatapos ni ${j.name} ang sync",
                        ),
                      ),
                      subtitle: Text(
                        j.last > 0
                            ? tr(
                                'Last sync ${_when(j.last)} · since ${j.since}',
                                'Huling sync ${_when(j.last)} · mula ${j.since}',
                              )
                            : 'since ${j.since}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: tr('Forget', 'Kalimutan'),
                        onPressed: () => s.forgetOpen(j.id),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 32),
            ValueListenableBuilder<List<String>>(
              valueListenable: s.log,
              builder: (_, l, __) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final e in l)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(e),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
