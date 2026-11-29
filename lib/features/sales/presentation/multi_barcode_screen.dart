import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';

import '../../catalog/domain/product.dart';
import '../domain/scanned_sale.dart';

/// Camera adapter. No product recognition or quantity is inferred from images.
class MultiBarcodeScreen extends StatefulWidget {
  const MultiBarcodeScreen({super.key, required this.products});
  final List<Product> products;
  @override
  State<MultiBarcodeScreen> createState() => _MultiBarcodeScreenState();
}

class _MultiBarcodeScreenState extends State<MultiBarcodeScreen>
    with WidgetsBindingObserver {
  final camera = MobileScannerController(detectionSpeed: DetectionSpeed.normal);
  final basket = BarcodeBasket();
  bool busy = false;
  String? message;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!camera.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed && !busy) {
      camera.start();
    } else {
      camera.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    camera.dispose();
    super.dispose();
  }

  void detect(BarcodeCapture capture) {
    if (basket.capture(capture.barcodes.map((b) => b.rawValue ?? '')) &&
        mounted) {
      setState(() => message = null);
    }
  }

  Future<void> photograph(ImageSource source) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await camera.stop();
      final file = await ImagePicker().pickImage(
        source: source,
        imageQuality: 95,
      );
      if (file == null) return;
      final result = await camera.analyzeImage(file.path);
      if (!mounted) return;
      if (result == null || result.barcodes.isEmpty) {
        setState(
          () => message = 'لم يظهر باركود مقروء في الصورة. قرّب الباركود أو استخدم المسح المباشر.',
        );
      } else {
        detect(result);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'تعذّرت قراءة الصورة. جرّب المسح المباشر أو أدخل الباركود من صفحة البيع.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        try {
          await camera.start();
        } catch (_) {
          if (mounted) {
            setState(
              () => message = 'تعذّر تشغيل الكاميرا. تحقق من إذن الكاميرا.',
            );
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'مسح منتجات البيع',
      onBack: () => Navigator.pop(context),
      actions: [
        IconButton(
          tooltip: 'الفلاش',
          onPressed: busy ? null : () => camera.toggleTorch(),
          icon: const Icon(Icons.flash_on_outlined),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: busy || basket.codes.isEmpty
              ? null
              : () => Navigator.pop(context, basket.codes),
          icon: const Icon(Icons.shopping_cart_checkout),
          label: Text('تحديد كميات ${basket.codes.length} أصناف'),
        ),
      ),
    ),
    body: Column(
      children: [
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .32).clamp(150, 300),
          child: MobileScanner(
            controller: camera,
            onDetect: detect,
            errorBuilder: (_, _) => const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'اسمح باستخدام الكاميرا من إعدادات الهاتف، أو ارجع وأدخل الباركود يدويًا.',
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            children: [
              const Text(
                'امسح باركود كل صنف مرة واحدة. تحدد كمية الحليب والعصير وغيرها في الخطوة التالية.',
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => photograph(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('تصوير عدة باركودات'),
                  ),
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => photograph(ImageSource.gallery),
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('قراءة صورة'),
                  ),
                ],
              ),
              if (busy) const LinearProgressIndicator(),
              if (message != null) Text(message!),
              if (basket.full) const Text('وصلت إلى الحد الأقصى: 100 صنف.'),
            ],
          ),
        ),
        Expanded(
          child: basket.codes.isEmpty
              ? const Center(child: Text('الأصناف المقروءة ستظهر هنا'))
              : ListView.builder(
                  itemCount: basket.codes.length,
                  itemBuilder: (_, i) {
                    final code = basket.codes[i];
                    final p = widget.products
                        .where((p) => p.barcode == code)
                        .firstOrNull;
                    return ListTile(
                      leading: Icon(
                        p == null
                            ? Icons.help_outline
                            : Icons.check_circle_outline,
                      ),
                      title: Text(p?.name ?? 'باركود غير مسجّل'),
                      subtitle: Text(code, textDirection: TextDirection.ltr),
                      trailing: IconButton(
                        tooltip: 'إزالة الباركود',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => basket.remove(code)),
                      ),
                    );
                  },
                ),
        ),
      ],
    ),
  );
}
