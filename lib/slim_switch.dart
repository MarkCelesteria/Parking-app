import 'package:flutter/material.dart';

/// Thin on/off switch: slim pill track with a round white thumb inside it
/// (same face as the Android Settings toggle, just thinner).
class SlimSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged; // null = disabled
  const SlimSwitch({super.key, required this.value, required this.onChanged});

  static const _w = 42.0; // track length
  static const _h = 24.0; // track thickness
  static const _pad = 3.0; // gap between thumb and track edge

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = onChanged != null;
    const d = _h - 2 * _pad; // thumb size
    return Opacity(
      opacity: on ? 1 : 0.4,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: on ? () => onChanged!(!value) : null,
        child: SizedBox(
          width: _w + 8,
          height: 32,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              width: _w,
              height: _h,
              padding: const EdgeInsets.all(_pad),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? cs.primary : cs.onSurface.withOpacity(0.3),
                borderRadius: BorderRadius.circular(_h / 2),
              ),
              child: Container(
                width: d,
                height: d,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Drop-in for SwitchListTile using [SlimSwitch].
class SlimSwitchTile extends StatelessWidget {
  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;
  const SlimSwitchTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.contentPadding,
  });

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: contentPadding,
        title: title,
        subtitle: subtitle,
        trailing: SlimSwitch(value: value, onChanged: onChanged),
        enabled: onChanged != null,
        onTap: onChanged == null ? null : () => onChanged!(!value),
      );
}