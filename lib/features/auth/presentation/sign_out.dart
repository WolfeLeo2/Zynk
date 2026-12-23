import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/services/auth_service.dart';

/// Signs out, which clears this device. Changes that have not reached the
/// server would be lost, so it says how many there are and offers to send them
/// first. With [ask] off it only stops for that. Returns whether they left.
Future<bool> signOutSafely(
  BuildContext context,
  WidgetRef ref, {
  bool ask = true,
}) async {
  // Read before waiting: the screen may close while a dialog is open.
  final auth = ref.read(authServiceProvider);
  final repo = ref.read(repositoryProvider);

  final waiting = await repo.unsentChanges();
  if (waiting > 0 || ask) {
    if (!context.mounted) return false;
    final sure = await showDialog<bool>(
      context: context,
      builder: (_) => waiting > 0
          ? _UnsentDialog(waiting: waiting, send: repo.waitUntilSent)
          : const _SureDialog(),
    );
    if (sure != true) return false;
  }
  await auth.signOut();
  return true;
}

class _SureDialog extends StatelessWidget {
  const _SureDialog();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Sign out?'),
    content: const Text(
      'You will need your email and password to come back. To let someone '
      'else use this device, lock it instead.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Stay signed in'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Sign out'),
      ),
    ],
  );
}

class _UnsentDialog extends StatefulWidget {
  final int waiting;
  final Future<int> Function() send;

  const _UnsentDialog({required this.waiting, required this.send});

  @override
  State<_UnsentDialog> createState() => _UnsentDialogState();
}

class _UnsentDialogState extends State<_UnsentDialog> {
  late int _waiting = widget.waiting;
  bool _sending = false;
  bool _failed = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    final left = await widget.send();
    if (!mounted) return;
    if (left == 0) return Navigator.pop(context, true);
    setState(() {
      _waiting = left;
      _sending = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      _waiting == 1
          ? 'One change has not been sent'
          : '$_waiting changes have not been sent',
    ),
    content: Text(
      _failed
          ? 'Sending did not work. Check your connection and try again.'
          : 'Signing out clears this device, so anything not sent is lost.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Stay signed in'),
      ),
      TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: _sending ? null : () => Navigator.pop(context, true),
        child: const Text('Sign out without sending'),
      ),
      FilledButton(
        onPressed: _sending ? null : _send,
        child: Text(_sending ? 'Sending…' : 'Send, then sign out'),
      ),
    ],
  );
}
