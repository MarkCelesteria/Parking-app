const _l2d = {'O': '0', 'Q': '0', 'D': '0', 'I': '1', 'L': '1', 'S': '5', 'B': '8', 'Z': '2', 'G': '6', 'T': '7'};
const _d2l = {'0': 'O', '1': 'I', '5': 'S', '8': 'B', '2': 'Z', '6': 'G', '4': 'A'};

String normalizePlate(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

String? matchPlate(String s) {
  for (final t in ['LLLDDDD', 'LLLDDD', 'DDDLLL', 'DDDDLLL']) {
    if (s.length != t.length) continue;
    final out = StringBuffer();
    var ok = true;
    for (var i = 0; i < s.length && ok; i++) {
      final c = s[i];
      final isDigit = RegExp(r'\d').hasMatch(c);
      final x = t[i] == 'L' ? (isDigit ? _d2l[c] : c) : (isDigit ? c : _l2d[c]);
      if (x == null) {
        ok = false;
      } else {
        out.write(x);
      }
    }
    if (ok) return out.toString();
  }
  return null;
}

List<String> lookalikes(String p) {
  const alt = {'M': 'WH', 'W': 'MH', 'H': 'MW', 'F': 'E', 'E': 'F'};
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