import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'expiry_providers.dart';
import 'unified_catalog_screen.dart';

/// Local-only access never opens sales, account management or cached server roles.
class OfflineExpiryAccess extends ConsumerWidget {
  const OfflineExpiryAccess({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(offlineExpiryScopeProvider).value;
    if (scope == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: OutlinedButton.icon(
        icon: const Icon(Icons.offline_pin_outlined),
        label: const Text('فتح المنتجات المحفوظة دون اتصال'),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => UnifiedCatalogScreen(scope: scope, offline: true),
          ),
        ),
      ),
    );
  }
}
