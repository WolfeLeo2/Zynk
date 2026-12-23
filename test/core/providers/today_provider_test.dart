import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/core/providers/today_provider.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final evening = DateTime(2026, 12, 22, 22);

  test('changes after local midnight, every night', () {
    fakeAsync((async) {
      final c = ProviderContainer(
        overrides: [nowProvider.overrideWithValue(async.getClock(evening).now)],
      );
      c.listen(todayProvider, (_, _) {});
      expect(c.read(todayProvider), DateTime(2026, 12, 22));
      async.elapse(const Duration(hours: 1, minutes: 59));
      expect(c.read(todayProvider), DateTime(2026, 12, 22));
      async.elapse(const Duration(minutes: 2));
      expect(c.read(todayProvider), DateTime(2026, 12, 23));
      async.elapse(const Duration(hours: 24));
      expect(c.read(todayProvider), DateTime(2026, 12, 24));
      c.dispose();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('catches up when the phone slept through midnight', () {
    var now = evening;
    final c = ProviderContainer(
      overrides: [nowProvider.overrideWithValue(() => now)],
    );
    addTearDown(c.dispose);
    c.listen(todayProvider, (_, _) {});
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2026, 12, 23, 7);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(c.read(todayProvider), DateTime(2026, 12, 23));
  });
}
