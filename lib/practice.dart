import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'db.dart';
import 'ocr.dart';
import 'profile.dart';
import 'plate.dart';
import 'plate_review.dart';

/// Desktop practice never writes to the active database.
class PracticePage extends StatefulWidget {
  final Profile profile;
  const PracticePage({super.key, required this.profile});
  @override
  State<PracticePage> createState() => _PracticeState();
}

class _PracticeState extends State<PracticePage> {
  final input = TextEditingController(
    text: 'NAB 1234, HAB 7234, MAB 7234, MAB 7234, MAB 7234, MAB 7234',
  );
  final records = <String, String>{};
  String? image, message;
  bool busy = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> photo() async {
    final f = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'bmp'],
    );
    final path = f?.files.single.path;
    if (path == null || !mounted) return;
    setState(() {
      busy = true;
      image = path;
      message = null;
    });
    try {
      final result = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', _recognize],
        environment: {'PARKIT_PHOTO': path},
      ).timeout(const Duration(seconds: 30));
      if (result.exitCode != 0) throw StateError('Windows OCR unavailable');
      final lines = (result.stdout as String)
          .trim()
          .split(RegExp(r'[\r\n]+'))
          .map(normalizePlate)
          .where((s) => s.isNotEmpty)
          .toList();
      final reads = <String>{};
      for (var i = 0; i < lines.length; i++) {
        final p = matchPlateLogo(lines[i]);
        if (p != null) reads.add(p);
        if (i > 0 && lines[i - 1].length < 5 && lines[i].length < 5) {
          final pair = matchPlateLogo(lines[i - 1] + lines[i]);
          if (pair != null) reads.add(pair);
        }
      }
      if (!mounted) return;
      input.text = reads.isEmpty ? lines.join(', ') : reads.join(', ');
      if (reads.isEmpty) {
        setState(
          () => message = 'No clear plate found. Try a closer, brighter photo or type the plate.',
        );
      } else {
        await review();
      }
    } catch (_) {
      if (mounted)
        setState(
          () => message = 'Windows could not read this photo. Check the installed OCR language or type a sample.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review() async {
    final frames = input.text
        .split(',')
        .map(normalizePlate)
        .map(matchPlateLogo)
        .whereType<String>()
        .toList();
    if (frames.isEmpty) {
      setState(() => message = 'Enter a plate such as MAB 7234.');
      return;
    }
    final known = {...await AppDb.instance.knownPlates(), ...records.keys};
    final votes = PlateVotes();
    String? winner;
    for (final f in frames) {
      winner = votes.add(f, known: known.contains(f)) ?? winner;
    }
    final plate = winner ?? frames.first;
    final choices = {plate, ...savedSuggestions(plate, known), ...frames};
    if (!mounted) return;
    final pick = await reviewPlate(
      context,
      plate,
      choices.toList(),
      saved: known,
    );
    if (pick != null && mounted)
      setState(() {
        records[pick] = vehicleTypeOf(pick);
        message =
            'Practice only · $pick recorded here. Your profile is unchanged.';
      });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Practice · ${widget.profile.name}')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Try a plate',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 10),
            const Text(
              'Practice records disappear when you leave. Use the normal plate field in your profile to save real visits.',
            ),
            const SizedBox(height: 16),
            if (Platform.isWindows)
              OutlinedButton.icon(
                onPressed: busy ? null : photo,
                icon: const Icon(Icons.photo_outlined),
                label: const Text('Read a photo on this laptop'),
              ),
            if (busy) const LinearProgressIndicator(),
            if (image != null)
              Image.file(
                File(image!),
                height: 180,
                cacheWidth: 840,
                errorBuilder: (_, __, ___) =>
                    const Text('Unable to display image'),
              ),
            const SizedBox(height: 18),
            TextField(
              controller: input,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Camera readings',
                helperText:
                    'Type one plate or separate repeated readings with commas.',
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final e in {
                  'M / N / H and 7 / 1':
                      'NAB1234,HAB7234,MAB7234,MAB7234,MAB7234,MAB7234',
                  '0 / O and 8 / B': 'ABO1B20,ABO1820',
                  'Motorcycle': '123MNH,123NNH',
                }.entries)
                  ActionChip(
                    label: Text(e.key),
                    onPressed: () => setState(() {
                      input.text = e.value;
                      message = null;
                      image = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : review,
              child: const Text('Check reading'),
            ),
            if (message != null)
              Padding(padding: const EdgeInsets.all(12), child: Text(message!)),
            for (final r in records.entries)
              ListTile(
                leading: Icon(
                  r.value == 'car' ? Icons.directions_car : Icons.two_wheeler,
                ),
                title: Text(r.key),
                trailing: Text(kVehicleTypes[r.value]!),
              ),
          ],
        ),
      ),
    ),
  );
}

// Use Windows' installed offline recognizer. The path is data, never script text.
const _recognize = r'''
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime] | Out-Null
[Windows.Storage.Streams.IRandomAccessStreamWithContentType,Windows.Storage.Streams,ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime] | Out-Null
$asTask=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation*' } | Select-Object -First 1
function Wait-ImageResult($op,$type){
  $task=$asTask.MakeGenericMethod($type).Invoke($null,@($op))
  $task.GetAwaiter().GetResult()
}
$file=Wait-ImageResult ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:PARKIT_PHOTO)) ([Windows.Storage.StorageFile])
$stream=Wait-ImageResult ($file.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
$decoder=Wait-ImageResult ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bmp=Wait-ImageResult ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
$engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
$output=Wait-ImageResult ($engine.RecognizeAsync($bmp)) ([Windows.Media.Ocr.OcrResult])
$output.Lines | ForEach-Object {$_.Text}
''';
