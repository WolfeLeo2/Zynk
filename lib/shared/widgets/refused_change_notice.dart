import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/config/powersync.dart';

/// Tells the person when the server refused something they saved.
class RefusedChangeNotice extends StatefulWidget {
  final Widget child;

  const RefusedChangeNotice({super.key, required this.child});

  @override
  State<RefusedChangeNotice> createState() => _RefusedChangeNoticeState();
}

class _RefusedChangeNoticeState extends State<RefusedChangeNotice> {
  late final StreamSubscription<int> _sub;

  @override
  void initState() {
    super.initState();
    _sub = refusedChanges.listen((count) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              count == 1
                  ? 'One change could not be saved'
                  : '$count changes could not be saved',
            ),
          ),
        );
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
