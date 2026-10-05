/// Uppercase and strip everything except A-Z and 0-9 ("abc 1234" -> "ABC1234").
String normalizePlate(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');