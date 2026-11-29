import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'stock_app_bar.dart';

/// Scanner adapter: UI returns a barcode; product lookup stays in providers.
class BarcodeScreen extends StatefulWidget {
  const BarcodeScreen({super.key});
  @override
  State<BarcodeScreen> createState() => _BarcodeScreenState();
}

class _BarcodeScreenState extends State<BarcodeScreen>
    with WidgetsBindingObserver {
  final controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool returned = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!controller.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed) {
      controller.start();
    } else {
      controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'مسح الباركود',
      onBack: () => Navigator.pop(context),
      actions: [
        IconButton(
          tooltip: 'تشغيل أو إطفاء الفلاش',
          onPressed: () => controller.toggleTorch(),
          icon: const Icon(Icons.flash_on),
        ),
      ],
    ),
    body: Stack(
      children: [
        MobileScanner(
          controller: controller,
          onDetect: (capture) {
            if (returned) return;
            for (final code in capture.barcodes) {
              final value = code.rawValue;
              if (value != null && value.isNotEmpty) {
                returned = true;
                Navigator.pop(context, value);
                break;
              }
            }
          },
          errorBuilder: (context, error) => const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'تعذر فتح الكاميرا. اسمح باستخدامها من إعدادات الهاتف، أو ارجع وأدخل الباركود يدويًا.',
              ),
            ),
          ),
        ),
        Center(
          child: IgnorePointer(
            child: Container(
              width: 280,
              height: 180,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xffc6f2df), width: 3),
              ),
            ),
          ),
        ),
        const Align(
          alignment: Alignment.bottomCenter,
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text('وجّه الباركود نحو الكاميرا'),
            ),
          ),
        ),
      ],
    ),
  );
}

Future<String?> scanBarcode(BuildContext context) =>
    Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const BarcodeScreen()));
