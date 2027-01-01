/// Uppercase and strip everything except A-Z and 0-9 ("abc 1234" -> "ABC1234").
String normalizePlate(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

const _l2d = {
  'O': '0',
  'Q': '0',
  'D': '0',
  'I': '1',
  'L': '1',
  'T': '7',
  'S': '5',
  'B': '8',
  'Z': '2',
  'G': '6',
  'A': '4',
};
const _d2l = {
  '0': 'O',
  '1': 'I',
  '5': 'S',
  '8': 'B',
  '2': 'Z',
  '6': 'G',
  '4': 'A',
  '7': 'T',
};

// L = letter, D = digit
const _carShapes = ['LLLDDDD', 'LLLDDD', 'LLLDD', 'DDDDDD'];
const _motoShapes = [
  'DDDLLL',
  'LDDDLL',
  'LLDDDL',
  'DLLLDD',
  'LDDDDL',
  'LDLDDD',
  'LDDLDD',
  'LLDDDDD',
  'LLDDDD',
  'DDDDDDDDDD',
  'DDDDDDDDDDD',
  'DDDDDDDDDDDDDDD',
];

/// Returns the plate corrected to the layout needing the fewest fixes, or null.
String? matchPlate(String s) {
  String? best;
  var bestFix = 99;
  for (final t in [..._carShapes, ..._motoShapes]) {
    if (s.length != t.length) continue;
    final out = StringBuffer();
    var fix = 0;
    var ok = true;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      final isDigit = RegExp(r'\d').hasMatch(c);
      final x = t[i] == 'L' ? (isDigit ? _d2l[c] : c) : (isDigit ? c : _l2d[c]);
      if (x == null) {
        ok = false;
        break;
      }
      if (x != c) fix++;
      out.write(x);
    }
    if (ok && fix < bestFix) {
      best = out.toString();
      bestFix = fix;
    }
  }
  return best;
}

/// 'motorcycle' if the plate layout is a motorcycle layout, else 'car'.
String vehicleTypeOf(String plate) {
  final shape = plate
      .split('')
      .map((c) => RegExp(r'\d').hasMatch(c) ? 'D' : 'L')
      .join();
  return _motoShapes.contains(shape) ? 'motorcycle' : 'car';
}

/// The plate itself plus versions with one look-alike letter swapped (OCR mistakes).
List<String> lookalikes(String p) {
  const alt = {
    'M': 'WH',
    'W': 'MH',
    'H': 'MW',
    'F': 'E',
    'E': 'F',
    '1': '7',
    '7': '1',
    'O': 'QD',
    'Q': 'OD',
    'D': 'OQ',
    'V': 'Y',
    'Y': 'V',
    'S': '5',
    '5': 'S',
  };
  final out = <String>{p};
  for (var i = 0; i < p.length; i++) {
    final s = alt[p[i]];
    if (s == null) continue;
    for (final a in s.split('')) {
      out.add(p.replaceRange(i, i + 1, a));
    }
  }
  // monument logo read as "1" between letters and digits: ABC1234 <-> ABC234
  if (RegExp(r'^[A-Z]{3}1\d{3}$').hasMatch(p))
    out.add(p.replaceRange(3, 4, ''));
  if (RegExp(r'^[A-Z]{3}\d{3}$').hasMatch(p)) {
    out.add('${p.substring(0, 3)}1${p.substring(3)}');
  }
  return out.toList();
}

// These groups apply to camera suggestions only. They do not grant exemptions,
// apply subscriptions, transfer balances or merge vehicle records.
const _similar = [
  '17ILT',
  'MNHW',
  '0OQD',
  '2Z',
  '5S',
  '8B',
  '6G',
  '4A',
  'EF',
  'UVY',
  'PR',
  'CG',
  'KX',
  'BD',
  '38',
  '69',
  'VW',
];
List<String> characterChoices(String c) => <String>{
  c,
  for (final group in _similar)
    if (group.contains(c)) ...group.split(''),
}.toList();

bool closeReading(String a, String b) {
  if (a.length != b.length) return lookalikes(a).contains(b);
  var changes = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] == b[i]) continue;
    if (++changes > 2 || !characterChoices(a[i]).contains(b[i])) return false;
  }
  return true;
}

List<String> confusables(String p) {
  final out = <String>{...lookalikes(p)}..remove(p);
  for (var i = 0; i < p.length; i++) {
    for (final x in characterChoices(p[i]).skip(1)) {
      out.add(p.replaceRange(i, i + 1, x));
    }
  }
  return out.toList();
}

/// Index only local saved vehicles. Bound the search to two confusable glyphs.
List<String> savedSuggestions(String p, Set<String> saved) {
  if (saved.isEmpty) return [];
  final picks = <String>{};
  final variants = confusables(p);
  for (final v in variants) {
    if (saved.contains(v)) picks.add(v);
  }
  for (var i = 0; i < p.length && picks.length < 6; i++) {
    for (final a in characterChoices(p[i]).skip(1)) {
      final first = p.replaceRange(i, i + 1, a);
      for (var j = i + 1; j < p.length; j++) {
        for (final b in characterChoices(p[j]).skip(1)) {
          final second = first.replaceRange(j, j + 1, b);
          if (saved.contains(second)) picks.add(second);
        }
      }
    }
  }
  return picks.take(6).toList();
}

/// A logo can add one extra character: the monument reads as "1" between the
/// letters and digits, the round sticker as "O" at the end. Also try the text
/// without that character and keep the reading that needs the fewest fixes.
String? matchPlateLogo(String s) {
  int fixes(String a, String b) {
    var n = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) n++;
    }
    return n;
  }

  String? best;
  var bestFix = 99;
  void tryIt(String t) {
    final p = matchPlate(t);
    if (p == null) return;
    final f = fixes(t, p);
    if (f < bestFix) {
      best = p;
      bestFix = f;
    }
  }

  tryIt(s); // as read (wins ties)
  if (s.length > 4 && '1ILA'.contains(s[3])) {
    tryIt(s.replaceRange(3, 4, ''));
  }
  if (s.length > 4 && 'O0QD'.contains(s[s.length - 1])) {
    tryIt(s.substring(0, s.length - 1));
  }
  return best;
}
