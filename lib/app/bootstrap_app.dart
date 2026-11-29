import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme/stock_theme.dart';
import '../core/widgets/startup_splash.dart';
import '../core/widgets/stock_widgets.dart';
import 'app.dart';

class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key, required this.initialize});
  final Future<void> Function() initialize;
  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  Future<void>? running;
  bool ready = false, failed = false;
  @override
  void initState() {
    super.initState();
    unawaited(start());
  }

  Future<void> start() async {
    if (mounted) setState(() => failed = false);
    // Reuse an in-flight SDK initialization; a timeout never starts a duplicate.
    running ??= widget.initialize().then(
      (_) {
        if (mounted) {
          setState(() {
            ready = true;
            failed = false;
          });
        }
      },
      onError: (Object e, StackTrace st) {
        running = null;
        Error.throwWithStackTrace(e, st);
      },
    );
    try {
      await running!.timeout(const Duration(seconds: 15));
    } catch (_) {
      if (mounted && !ready) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => ready
      ? const SmartStockApp()
      : MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: StockTheme.build(Brightness.light),
          home: failed
              ? Scaffold(
                  body: SafeArea(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const BrandMark(size: 70),
                            const SizedBox(height: 24),
                            const Text(
                              'تعذر بدء الاتصال',
                              style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'تحقق من الإنترنت ثم أعد المحاولة.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              onPressed: start,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('إعادة المحاولة'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : const StartupSplash(),
        );
}
