import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/home_sync/home_sync.dart';

/// Asks for the address and code the receiver printed.
class HomeSyncDialog extends StatefulWidget {
  const HomeSyncDialog({super.key, required this.sync});

  final HomeSync sync;

  @override
  State<HomeSyncDialog> createState() => _HomeSyncDialogState();
}

class _HomeSyncDialogState extends State<HomeSyncDialog> {
  late final _address = TextEditingController(text: widget.sync.address);
  late final _code = TextEditingController(text: widget.sync.code);
  bool _rejected = false;

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final accepted = await widget.sync.turnOn(_address.text, _code.text);
    if (!mounted) return;
    if (!accepted) {
      setState(() => _rejected = true);
      return;
    }
    unawaited(widget.sync.send());
    Navigator.of(context).pop();
  }

  Future<void> _turnOff() async {
    await widget.sync.turnOff();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Home sync'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Sends a copy of your data to the receiver on your own computer.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _address,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Address',
                hintText: '100.x.y.z:8765',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Code',
                errorText: _rejected
                    ? 'Use the address and code the receiver printed.'
                    : null,
                errorMaxLines: 2,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.sync.isOn)
          TextButton(onPressed: _turnOff, child: const Text('Turn off')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save and send')),
      ],
    );
  }
}
