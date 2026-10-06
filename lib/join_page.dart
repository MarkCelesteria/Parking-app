import 'package:flutter/material.dart';

import 'db.dart';
import 'profile.dart';

/// Placeholder: later this will list nearby Host devices to connect to.
class JoinPage extends StatelessWidget {
  final void Function(BuildContext, Profile) onOpen;
  const JoinPage({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Join')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bluetooth_searching, size: 64),
              const SizedBox(height: 16),
              const Text('Searching for nearby hosts...'),
              const SizedBox(height: 8),
              const Text(
                'Coming soon: nearby Host devices will be listed here.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () async {
                  final p = Profile.join();
                  await AppDb.instance.use(p);
                  if (context.mounted) onOpen(context, p);
                },
                child: const Text('Skip for now (scan only)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}