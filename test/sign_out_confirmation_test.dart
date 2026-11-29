import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/auth/presentation/confirm_sign_out.dart';

import 'support/fakes.dart';

class SignOutAuth extends FakeAuth {
  int logouts = 0;
  bool fail = false;
  String identity = 'user';
  @override
  String? get currentUserId => signedIn ? identity : null;
  @override
  Future<void> logout() async {
    logouts++;
    if (fail) throw StateError('تعذر إنهاء الجلسة');
    await super.logout();
  }
}

void main() {
  late SignOutAuth auth;
  late ProviderContainer container;
  late int cleanups;

  setUp(() {
    auth = SignOutAuth();
    cleanups = 0;
    container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
    );
  });
  tearDown(() async {
    container.dispose();
    await auth.signals.close();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => confirmSignOut(
                    context,
                    ref,
                    beforeSignOut: () async {
                      cleanups++;
                    },
                  ),
                  child: const Text('طلب الخروج'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('طلب الخروج'));
    await tester.pumpAndSettle();
    expect(find.text('تسجيل الخروج؟'), findsOneWidget);
    expect(auth.logouts, 0);
    expect(cleanups, 0);
  }

  testWidgets('cancel keeps the session and notification registration intact', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('cancel-sign-out')));
    await tester.pumpAndSettle();
    expect(auth.signedIn, isTrue);
    expect(auth.logouts, 0);
    expect(cleanups, 0);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('dismissing the confirmation does not sign out', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(auth.logouts, 0);
    expect(cleanups, 0);
    expect(auth.signedIn, isTrue);
  });

  testWidgets('confirmation cleans up and signs out exactly once', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-sign-out')));
    await tester.pumpAndSettle();
    expect(auth.logouts, 1);
    expect(cleanups, 1);
    expect(auth.signedIn, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'a changed account is never signed out by an earlier confirmation',
    (tester) async {
      await open(tester);
      auth.identity = 'another-user';
      await tester.tap(find.byKey(const ValueKey('confirm-sign-out')));
      await tester.pumpAndSettle();
      expect(auth.logouts, 0);
      expect(cleanups, 0);
      expect(auth.currentUserId, 'another-user');
    },
  );

  testWidgets('sign out failure stays visible and releases the action state', (
    tester,
  ) async {
    auth.fail = true;
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-sign-out')));
    await tester.pumpAndSettle();
    expect(auth.logouts, 1);
    expect(auth.signedIn, isTrue);
    expect(find.text('تعذر إنهاء الجلسة'), findsOneWidget);
    expect(container.read(actionProvider).isLoading, isFalse);
  });
}
