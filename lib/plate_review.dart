import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'plate.dart';
import 'settings.dart';

Future<String?> reviewPlate(
  BuildContext context,
  String initial,
  List<String> candidates, {
  Set<String> saved = const {},
  String? previous,
  Future<Uint8List>? preview,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => PlateReview(
    initial: initial,
    candidates: candidates,
    saved: saved,
    preview: preview,
    previous: previous,
  ),
);

class PlateReview extends StatefulWidget {
  final String initial;
  final List<String> candidates;
  final Set<String> saved;
  final String? previous;
  final Future<Uint8List>? preview;
  const PlateReview({
    super.key,
    required this.initial,
    required this.candidates,
    required this.saved,
    this.previous,
    this.preview,
  });
  @override
  State<PlateReview> createState() => _PlateReviewState();
}

class _PlateReviewState extends State<PlateReview> {
  late final input = TextEditingController(text: widget.initial);
  String get plate => normalizePlate(input.text);
  int? selected;
  bool typing = false;
  @override
  void dispose() {
    input.dispose();
    // A review-only image must not stay in Flutter's shared image cache.
    widget.preview?.then<void>((bytes) {
      MemoryImage(bytes).evict();
    }, onError: (Object _) {});
    super.dispose();
  }

  void change(String s) => setState(() {
    input.text = s;
    selected = null;
  });
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final options = widget.candidates.toSet();
    final ix = selected;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('Check the plate', 'Tingnan ang plaka'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Tap a wrong letter or number to fix it.',
              'Pindutin ang maling letra o numero.',
            ),
          ),
          const SizedBox(height: 14),
          if (widget.preview != null)
            FutureBuilder<Uint8List>(
              future: widget.preview,
              builder: (c, s) => s.hasData
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Image.memory(
                        s.data!,
                        height: 108,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          if (typing)
            TextField(
              controller: input,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
                LengthLimitingTextInputFormatter(20),
              ],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('Plate number', 'Numero ng plaka'),
              ),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                for (var i = 0; i < plate.length; i++)
                  Semantics(
                    label: 'Character ${i + 1} · ${plate[i]}',
                    child: Material(
                      color: ix == i
                          ? cs.primary
                          : options.any(
                              (v) => i >= v.length || v[i] != plate[i],
                            )
                          ? cs.tertiaryContainer
                          : cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => setState(() => selected = i),
                        child: SizedBox(
                          width: 37,
                          height: 52,
                          child: Center(
                            child: Text(
                              plate[i],
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: ix == i ? cs.onPrimary : cs.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (ix != null && !typing)
            Wrap(
              spacing: 8,
              children: [
                for (final x in characterChoices(plate[ix]).skip(1))
                  ActionChip(
                    label: Text(x, style: const TextStyle(fontSize: 20)),
                    onPressed: () => change(plate.replaceRange(ix, ix + 1, x)),
                  ),
              ],
            ),
          TextButton.icon(
            onPressed: () => setState(() {
              selected = null;
              typing = !typing;
            }),
            icon: Icon(typing ? Icons.touch_app : Icons.keyboard),
            label: Text(
              typing
                  ? 'Tap characters'
                  : tr('Type instead', 'I-type ang plaka'),
            ),
          ),
          if (options.length > 1)
            for (final item in options)
              ListTile(
                leading: Icon(
                  plate == item ? Icons.check_circle : Icons.circle_outlined,
                ),
                title: Text(
                  item,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2,
                  ),
                ),
                subtitle: Text(
                  item == widget.previous
                      ? tr('Previous correction', 'Dating pagwawasto')
                      : widget.saved.contains(item)
                      ? tr('Saved vehicle', 'Nakatala na')
                      : item == widget.initial
                      ? tr('Camera reading', 'Basa ng kamera')
                      : tr('Other reading', 'Ibang basa'),
                ),
                onTap: () => change(item),
              ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('Cancel', 'Kanselahin')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: plate.isEmpty
                      ? null
                      : () => Navigator.pop(context, plate),
                  child: Text('${tr("Use", "Piliin")} $plate'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
