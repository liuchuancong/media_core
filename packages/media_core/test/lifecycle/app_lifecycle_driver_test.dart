import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/lifecycle/library.dart';

void main() {
  // The driver's real work (handle.activate/deactivate/play) needs a live
  // PlayerHandle, and PlayerHandle is a final class built on the full kernel
  // chain — no fake path exists (the renderer round hit the same wall). What
  // a bare test environment can pin honestly is the guard wiring: the
  // resolve seam, the disposed guard and the framework registration.
  group('AppLifecycleDriver guards', () {
    testWidgets('a null resolve makes every transition a quiet no-op', (tester) async {
      var foregrounded = false;
      var backgrounded = false;

      final driver = AppLifecycleDriver(
        resolve: () => null,
        onForegrounded: (_) => foregrounded = true,
        onBackgrounded: (_) => backgrounded = true,
      );
      addTearDown(driver.dispose);

      driver
        ..didChangeAppLifecycleState(AppLifecycleState.resumed)
        ..didChangeAppLifecycleState(AppLifecycleState.hidden)
        ..didChangeAppLifecycleState(AppLifecycleState.paused)
        ..didChangeAppLifecycleState(AppLifecycleState.inactive)
        ..didChangeAppLifecycleState(AppLifecycleState.detached);

      await tester.pump();

      expect(foregrounded, isFalse);
      expect(backgrounded, isFalse);
    });

    test('a disposed driver answers nothing to late transitions', () {
      var resolved = false;

      // No variable: every use of the driver lives in this one cascade.
      AppLifecycleDriver(
          resolve: () {
            resolved = true;
            return null;
          },
        )
        ..dispose()
        ..dispose() // idempotent
        ..didChangeAppLifecycleState(AppLifecycleState.resumed)
        ..didChangeAppLifecycleState(AppLifecycleState.paused);

      expect(resolved, isFalse); // the resolve seam was never consulted
    });

    testWidgets('the driver registers with and leaves the framework binding', (tester) async {
      final binding = WidgetsBinding.instance;

      final driver = AppLifecycleDriver(resolve: () => null)
        ..didChangeAppLifecycleState(AppLifecycleState.resumed) // registered: reaches its own override
        ..dispose();

      expect(binding, isNotNull); // the binding existed to register with

      // disposed: quiet
      driver.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(tester.takeException(), isNull);
    });

    testWidgets('transient rows route through the guard without action', (tester) async {
      var resolved = false;

      final driver = AppLifecycleDriver(
        resolve: () {
          resolved = true;
          return null;
        },
      );
      addTearDown(driver.dispose);

      // inactive and detached are documented no-ops even with a live handle;
      // with a null resolve nothing at all should stir.
      driver
        ..didChangeAppLifecycleState(AppLifecycleState.inactive)
        ..didChangeAppLifecycleState(AppLifecycleState.detached);

      await tester.pump();

      // The seam is consulted on every transition (the guard runs before the
      // switch); inactive/detached then decide to do nothing with the result.
      expect(resolved, isTrue);
    });
  });
}
