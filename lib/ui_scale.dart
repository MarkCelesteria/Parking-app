import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Size multiplier chosen by the user, applied on top of the automatic
/// screen fit. 1.0 = the automatic size.
class UiScale {
  static final value = ValueNotifier<double>(1.0);

  static Future<void> load() async {
    value.value =
        (await SharedPreferences.getInstance()).getDouble('ui_mult') ?? 1.0;
  }

  static Future<void> set(double v) async {
    value.value = v;
    await (await SharedPreferences.getInstance()).setDouble('ui_mult', v);
  }
}