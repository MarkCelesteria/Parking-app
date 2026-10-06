import 'package:flutter/material.dart';

import 'db.dart';
import 'profile.dart';

const kVehicleColors = <String, Color>{
  'white': Color(0xFFFFFFFF),
  'black': Color(0xFF212121),
  'gray': Color(0xFF9E9E9E),
  'red': Color(0xFFE53935),
  'blue': Color(0xFF1E88E5),
  'green': Color(0xFF43A047),
  'yellow': Color(0xFFFDD835),
  'brown': Color(0xFF795548),
};

String _two(int n) => n.toString().padLeft(2, '0');

String hm(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(t.hour)}:${_two(t.minute)}';
}

String ymd(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.year}-${_two(t.month)}-${_two(t.day)}';
}

/// One-line details of a visit, based on what the profile records.
String visitInfo(Visit v, Profile p) {
  final parts = <String>[];
  if (p.scanTime) parts.add('in ${hm(v.scanAt)}');
  if (p.paidTime && v.paidAt != null) parts.add('paid ${hm(v.paidAt!)}');
  if (v.paid && p.mode == PayMode.hours) parts.add('until ${hm(v.paidUntil)}');
  if (v.paid && p.mode == PayMode.subscription) {
    parts.add('valid to ${ymd(v.paidUntil)}');
  }
  if (!v.paid && v.paidAt != null && p.mode != PayMode.day) {
    parts.add('expired');
  }
  if (p.price > 0 && v.amount > 0) parts.add('₱${v.amount.toStringAsFixed(0)}');
  return parts.join(' · ');
}

String payLabel(Profile p) {
  final price = p.price > 0 ? ' · ₱${p.price.toStringAsFixed(0)}' : '';
  return switch (p.mode) {
    PayMode.day => 'Mark paid$price',
    PayMode.hours => 'Pay ${p.n}h$price',
    PayMode.subscription => 'Subscribe ${p.n}d$price',
  };
}

Widget colorDot(String? key, {double size = 16}) => kVehicleColors[key] == null
    ? Icon(Icons.block, size: size + 4, color: Colors.black38)
    : _dot(key, size);

Widget _dot(String? key, double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: kVehicleColors[key] ?? Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black26),
      ),
    );