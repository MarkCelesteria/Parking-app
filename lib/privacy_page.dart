import 'package:flutter/material.dart';

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  static const _items = <(String, String)>[
    (
      'What the app keeps',
      'Plate numbers, the time and day of each visit, vehicle type, color '
          '(if used), payments, and the lists you set up (exempt, watch list, '
          'subscriptions, advance payments).'
    ),
    (
      'Camera images',
      'The camera is used only to read the plate text, live, on this phone. '
          'Images are not saved and are not shown in the records. Only the '
          'plate text is kept.'
    ),
    (
      'Where the data is',
      'Records are stored on this phone only. They are not uploaded to a '
          'server.'
    ),
    (
      'Sharing between phones',
      'When a Host turns sync on, nearby Join phones that the Host accepts '
          'receive a copy of the records over a direct connection (Bluetooth / '
          'Wi-Fi). Only turn sync on with people you trust.'
    ),
    (
      'Exports and backups',
      'A backup file or a PDF contains the records. It is saved where you '
          'choose, and you are responsible for keeping it safe.'
    ),
    (
      'How long it is kept',
      'Older records are deleted automatically once a month, based on the '
          '"Keep data for" setting in the profile. You can also delete a '
          'record yourself.'
    ),
    (
      'Your responsibility',
      'Use the records only for running the parking area, and show them only '
          'to people who need them.'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy & data')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final e in _items) ...[
            Text(e.$1,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(e.$2),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}