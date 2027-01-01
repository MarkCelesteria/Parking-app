import 'package:flutter/material.dart';

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  static const _intro =
      'ParkIT helps parking operators record vehicles, payments and '
      'subscriptions. This page explains what the app stores, where it is '
      'kept, and how you stay in control of it.';

  static const _sections = <(String, List<String>)>[
    (
      '1. Information the app handles',
      [
        'Plate numbers, the day and time of each visit, vehicle type and, if '
            'you turn it on, vehicle color.',
        'Payments: amounts, paid time, unpaid balances, advance payments and '
            'subscriptions.',
        'Lists you create: exempt plates, the watch list (with your notes), '
            'prices and expenses.',
        'For sync: the username a Join phone enters.',
        'Random sync identifiers, optional operator names and activity history.',
      ],
    ),
    (
      '2. Camera and plate scanning',
      [
        'The camera is used only to read plate text. Reading is done on the '
            'phone itself.',
        'By default, only plate text is kept. If you enable photos, a '
            'cropped image of the scan area is saved with new visits on the Host and included in backups.',
        'Voice announcements use the phone’s speech engine. Nearby people may hear the plate.',
      ],
    ),
    (
      '3. Where your data is stored',
      [
        'Records are stored on this phone only, in the app\'s own storage. '
            'They are not uploaded to a server and the developer cannot see '
            'them.',
        'Anyone who can unlock the phone and open the app can see its '
            'records, so keep the phone protected with a screen lock.',
      ],
    ),
    (
      '4. Sync between phones',
      [
        'When a Host turns sync on, nearby Join phones that the Host accepts '
            'receive a copy of the records over a direct Bluetooth / Wi-Fi '
            'connection. No internet is used for this.',
        'Android requires the Location, Bluetooth and Nearby devices '
            'permissions to find nearby phones. The app does not read or '
            'store your location.',
        'Only turn sync on with people you trust. A Join phone keeps a copy '
            'of the data it received until it ends sync.',
      ],
    ),
    (
      '5. Backups and exports',
      [
        'Backups, receipts, photos and exported reports can contain private records. '
            'Daily backups go to the folder you choose. A cloud folder may upload them. '
            'Saved backups are separate copies and are not automatically deleted.',
        'You are responsible for keeping those files safe and for not '
            'sharing them with people who should not see them.',
      ],
    ),
    (
      '6. How long data is kept',
      [
        'Older records are deleted automatically once a month, based on the '
            '"Keep data for" setting in the profile.',
        'You can delete a record yourself at any time. Deleting a profile '
            'removes its records from the phone. Uninstalling the app '
            'removes all its data from the phone, except backup files you '
            'saved.',
      ],
    ),
    (
      '7. Updates from GitHub',
      [
        'ParkIT checks the public GitHub release when you open the app, up to once a day. Switch this off in General settings under Check for updates. GitHub receives network information such as your IP address. No profiles, plates, photos or payment records are sent.',
        'Downloads start only when you choose. Android asks for permission before installing an update.',
      ],
    ),
    (
      '8. Your responsibility as the operator',
      [
        'You decide what is recorded and why. Use the records only for '
            'running the parking area, and show them only to people who need '
            'them.',
        'You are responsible for following the privacy laws that apply to '
            'you, such as the Data Privacy Act of 2012 (RA 10173) in the '
            'Philippines, including telling your customers that plate '
            'numbers are recorded.',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy & data')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Privacy & data',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          const Text(_intro),
          const SizedBox(height: 20),
          for (final s in _sections) ...[
            Text(
              s.$1,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            for (final p in s.$2)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: s.$2.length == 1
                    ? SelectableText(p)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1, right: 8),
                            child: Text('•'),
                          ),
                          Expanded(child: Text(p)),
                        ],
                      ),
              ),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }
}
