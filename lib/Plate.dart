/// Uppercase and strip everything except A-Z and 0-9 ("abc 1234" -> "ABC1234").
String normalizePlate(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

const _l2d = {'O': '0', 'Q': '0', 'D': '0', 'I': '1', 'L': '1', 'S': '5', 'B': '8', 'Z': '2'};
const _d2l = {'0': 'O', '1': 'I', '5': 'S', '8': 'B', '2': 'Z', '6': 'G', '4': 'A'};

// L = letter, D = digit
const _carShapes = ['LLLDDDD', 'LLLDDD'];
const _motoShapes = [
  'DDDLLL', 'LDDDLL', 'LLDDDL', 'DLLLDD', 'LDDDDL',
  'LDLDDD', 'LDDLDD', 'LLDDDDD', 'LLDDDD',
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
  final shape =
      plate.split('').map((c) => RegExp(r'\d').hasMatch(c) ? 'D' : 'L').join();
  return _motoShapes.contains(shape) ? 'motorcycle' : 'car';
}

/// The plate itself plus versions with one look-alike letter swapped (OCR mistakes).
List<String> lookalikes(String p) {
  const alt = {'M': 'WH', 'W': 'MH', 'H': 'MW', 'F': 'E', 'E': 'F', '1': '7', '7': '1'};
  final out = <String>{p};
  for (var i = 0; i < p.length; i++) {
    final s = alt[p[i]];
    if (s == null) continue;
    for (final a in s.split('')) {
      out.add(p.replaceRange(i, i + 1, a));
    }
  }
  return out.toList();
}