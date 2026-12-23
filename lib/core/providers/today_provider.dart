import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The clock, so tests can set the time.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Local midnight at the start of today. Changes when the day does, so a shop
/// that never closes the app still sees the right day.
class TodayNotifier extends Notifier<DateTime> {
  Timer? _timer;

  @override
  DateTime build() {
    // Timers stop while the phone sleeps, so check again on coming back.
    final lifecycle = AppLifecycleListener(onResume: _check);
    ref.onDispose(() {
      _timer?.cancel();
      lifecycle.dispose();
    });
    return _schedule();
  }

  void _check() => state = _schedule();

  DateTime _schedule() {
    final now = ref.read(nowProvider)();
    _timer?.cancel();
    _timer = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      _check,
    );
    return DateTime(now.year, now.month, now.day);
  }
}

final todayProvider = NotifierProvider<TodayNotifier, DateTime>(
  TodayNotifier.new,
);
