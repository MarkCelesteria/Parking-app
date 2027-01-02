import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Size multiplier chosen by the user, applied on top of the automatic
/// screen fit. 1.0 = the automatic size.
class UiScale {
  static final value = ValueNotifier<double>(1.0);
  static const choices = [1.15, 1.0, 0.9, 0.8, 0.7, 0.6];
  // Keep the familiar 430-wide layout. Use the current window rather than
  // the physical display so resizing, rotation and split screen work too.
  static double fit(double width, double choice) {
    if (width <= 0 || !width.isFinite) return 1;
    final auto = width < 430 ? width / 430 : 1.0;
    final requested = choices.contains(choice) ? choice : 1.0;
    return (auto * requested).clamp(0.01, (width / 374).clamp(.01, 1.15));
  }

  static Future<void> load() async {
    final saved = (await SharedPreferences.getInstance()).get('ui_mult');
    value.value = saved is double && choices.contains(saved) ? saved : 1.0;
  }

  static Future<void> set(double v) async {
    value.value = v;
    await (await SharedPreferences.getInstance()).setDouble('ui_mult', v);
  }
}
