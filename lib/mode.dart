import 'package:shared_preferences/shared_preferences.dart';

enum AppMode { host, join }

class ModeStore {
  static Future<AppMode?> load() async {
    final v = (await SharedPreferences.getInstance()).getString('mode');
    return AppMode.values.where((m) => m.name == v).firstOrNull;
  }

  static Future<void> save(AppMode m) async =>
      (await SharedPreferences.getInstance()).setString('mode', m.name);

  static Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove('mode');
}