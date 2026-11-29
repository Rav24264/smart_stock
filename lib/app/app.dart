import '../features/auth/presentation/confirm_sign_out.dart';
import '../core/widgets/stock_app_bar.dart';
import '../features/records/presentation/record_providers.dart';

import 'dart:async';

import 'workspace_screens.dart';
import '../features/catalog/presentation/organized_products_screen.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../core/widgets/async_panel.dart';
import '../core/widgets/stock_widgets.dart';
import '../core/theme/stock_theme.dart';
import '../core/widgets/read_sync_strip.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/catalog/presentation/product_form_screen.dart';
import '../features/catalog/presentation/product_detail_screen.dart';
import '../features/dashboard/presentation/dashboard_screen.dart';
import '../features/notifications/presentation/alerts_screen.dart';
import '../features/notifications/presentation/push_providers.dart';
import '../features/reports/presentation/reports_screen.dart';
import '../features/sales/presentation/sales_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/team/presentation/team_screen.dart';
import '../features/auth/domain/registration.dart';
import '../features/platform/presentation/platform_screen.dart';
import '../features/expiry/presentation/unified_catalog_screen.dart';
import '../features/expiry/presentation/catalog_sync.dart';
import '../features/expiry/domain/expiry_entry.dart';
import '../features/expiry/presentation/expiry_providers.dart';
import '../features/expiry/presentation/offline_expiry_access.dart';

class SmartStockApp extends ConsumerWidget {
  const SmartStockApp({super.key, this.startupError});
  final String? startupError;
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Smart Stock',
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: StockTheme.build(Brightness.light),
    darkTheme: StockTheme.build(Brightness.dark),
    themeMode: ref.watch(themeProvider),
    home: startupError != null
        ? SetupScreen(error: startupError)
        : !ref.watch(configProvider).configured
        ? const SetupScreen()
        : const AuthGate(),
  );
}

class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key, this.error});
  final String? error;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const StockAppBar(title: 'Smart Stock'),
    body: PageBody(
      children: [
        const Icon(Icons.settings_suggest_outlined, size: 72),
        const SizedBox(height: 24),
        const Text('يلزم إكمال إعداد المتجر', style: TextStyle(fontSize: 24)),
        const SizedBox(height: 16),
        Text(
          error ?? 'لم تُضف بيانات الاتصال العامة بعد. افتح دليل deployment/START_HERE_AR.md وأكمل إعداد Supabase، ثم أعد بناء التطبيق بملف الإعدادات. لا توجد بيانات تجريبية في هذه النسخة.',
        ),
      ],
    ),
  );
}

class AuthGate extends ConsumerStatefulWidget {
  const AuthGate({super.key});
  @override
  ConsumerState<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<AuthGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      ref.invalidate(memberProvider);
      ref.invalidate(accountStatusProvider);
      invalidateStore(ref);
    }
  }

  bool recovery = false;
  bool storeMode = false;
  @override
  Widget build(BuildContext context) {
    ref.listen(authSignalProvider, (_, next) {
      if (next.value?.passwordRecovery == true && mounted) {
        setState(() => recovery = true);
      }
      if (next.value?.userId == null && mounted) {
        setState(() {
          recovery = false;
          storeMode = false;
        });
      }
    });
    ref.listen(accountStatusProvider, (_, next) {
      if (next.value?.application?.status == ApplicationStatus.approved &&
          ref.read(memberProvider).value == null) {
        ref.invalidate(memberProvider);
      }
    });
    final userId = ref.watch(authUserIdProvider);
    ref.listen(authUserIdProvider, (previous, next) {
      if (previous != null && previous != next) {
        unawaited(ref.read(readCacheProvider).clear());
        unawaited(
          ref
              .read(expiryNotificationsProvider)
              .clear()
              .catchError((Object _) {}),
        );
      }
    });
    if (userId == null && !recovery) return const LoginScreen();
    final accountValue = ref.watch(accountStatusProvider);
    final memberValue = ref.watch(memberProvider);
    final admin = accountValue.value;
    if (!recovery &&
        admin?.userId == userId &&
        admin?.platformAdmin == true &&
        !storeMode &&
        !accountValue.hasError) {
      final m = memberValue.value;
      return PlatformScreen(
        onOpenStore: m?.userId == userId && m?.active == true
            ? () => setState(() => storeMode = true)
            : null,
      );
    }
    if (recovery) {
      return PasswordScreen(onDone: () => setState(() => recovery = false));
    }
    return AsyncPanel(
      startup: true,
      extraFailureAction: const OfflineExpiryAccess(),
      onSignOut: () => confirmSignOut(context, ref),
      keepDataOnRefresh: true,
      value: memberValue,
      retry: () => ref.invalidate(memberProvider),
      builder: (member) {
        if (ref.read(authRepositoryProvider).currentUserId == null) {
          return const LoginScreen();
        }
        if (member != null &&
            member.userId != ref.read(authRepositoryProvider).currentUserId) {
          return _sessionMismatch();
        }
        return AsyncPanel(
          startup: true,
          extraFailureAction: const OfflineExpiryAccess(),
          onSignOut: () => confirmSignOut(context, ref),
          value: accountValue,
          keepDataOnRefresh: true,
          retry: () => ref.invalidate(accountStatusProvider),
          builder: (account) {
            if (account.userId !=
                ref.read(authRepositoryProvider).currentUserId) {
              return _sessionMismatch();
            }
            if (account.platformAdmin && !storeMode) {
              return PlatformScreen(
                onOpenStore: member?.active == true
                    ? () => setState(() => storeMode = true)
                    : null,
              );
            }
            if (member == null || !member.active) {
              final application = account.application;
              return Scaffold(
                body: SafeArea(
                  child: PageBody(
                    children: [
                      const SizedBox(height: 24),
                      const Center(child: BrandMark(size: 64)),
                      const SizedBox(height: 28),
                      HeroPanel(
                        eyebrow: application?.storeName ?? 'حالة الحساب',
                        title: member?.storeStatus == 'suspended'
                            ? 'المتجر موقوف مؤقتًا'
                            : member?.storeStatus == 'deleting'
                            ? 'المتجر قيد الحذف النهائي'
                            : application == null
                            ? 'الحساب غير مرتبط بمتجر نشط.'
                            : switch (application.status) {
                                ApplicationStatus.pending => 'بانتظار الموافقة',
                                ApplicationStatus.rejected =>
                                  'لم تتم الموافقة على طلبك',
                                ApplicationStatus.approved =>
                                  'جارٍ تجهيز حساب المتجر',
                              },
                        subtitle: member?.storeStatus == 'suspended'
                            ? 'أوقف مالك النظام الوصول لهذا المتجر. تواصل معه لإعادة التفعيل.'
                            : member?.storeStatus == 'deleting'
                            ? 'بدأ مالك النظام حذف المتجر وبياناته. لا يمكن تنفيذ عمليات جديدة.'
                            : application == null
                            ? 'تواصل مع مالك المتجر لتفعيل حسابك.'
                            : application.status == ApplicationStatus.pending
                            ? 'وصل طلب تسجيل متجرك إلى مالك النظام. بعد الموافقة ستتمكن من إدارة متجرك وفريقك.'
                            : application.rejectionReason ??
                                  'تواصل مع مالك النظام للاستفسار.',
                        icon: application?.status == ApplicationStatus.pending
                            ? Icons.hourglass_top_rounded
                            : Icons.storefront_outlined,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: () {
                          ref.invalidate(memberProvider);
                          ref.invalidate(accountStatusProvider);
                        },
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('تحديث حالة الحساب'),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => confirmSignOut(context, ref),
                        child: const Text('تسجيل الخروج'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (account.platformAdmin) {
              return Scaffold(
                body: Column(
                  children: [
                    SafeArea(
                      child: TextButton(
                        onPressed: () => setState(() => storeMode = false),
                        child: const Text('العودة لإدارة النظام'),
                      ),
                    ),
                    const Expanded(child: ConnectedApp()),
                  ],
                ),
              );
            }
            return const ConnectedApp();
          },
        );
      },
    );
  }

  Widget _sessionMismatch() => Scaffold(
    body: SafeArea(
      child: PageBody(
        children: [
          const EmptyState(
            'تعذر مطابقة جلسة الحساب. أعد تسجيل الدخول.',
            icon: Icons.lock_outline_rounded,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => confirmSignOut(context, ref),
            child: const Text('تسجيل الخروج'),
          ),
        ],
      ),
    ),
  );
}

final routerProvider = Provider<GoRouter>((ref) {
  ref.watch(memberProvider.select((v) => (v.value?.userId, v.value?.storeId)));
  final member = ref.read(memberProvider).requireValue!;
  final initial = member.owner && member.can('reports.view')
      ? '/dashboard'
      : member.can('sales.create')
      ? '/sales'
      : member.can('products.view')
      ? '/products'
      : '/more';
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/dashboard', builder: (_, _) => const WorkspaceHome()),
          GoRoute(
            path: '/sales',
            builder: (_, state) => PermissionScreen(
              permission: 'sales.create',
              child: SalesScreen(
                startInReview: state.uri.queryParameters['stage'] == 'review',
              ),
            ),
          ),
          GoRoute(
            path: '/products',
            builder: (_, state) => CatalogDestination(
              view: CatalogView.products,
              filter: ExpiryFilter.values.firstWhere(
                (f) => f.name == state.uri.queryParameters['period'],
                orElse: () => ExpiryFilter.all,
              ),
            ),
          ),
          GoRoute(
            path: '/products/new',
            builder: (_, _) => const PermissionScreen(
              permission: 'products.add',
              child: ProductFormScreen(),
            ),
          ),
          GoRoute(
            path: '/products/:id',
            builder: (_, s) => PermissionScreen(
              permission: 'products.view',
              child: ProductDetailScreen(id: s.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/reports',
            builder: (_, _) =>
                const CatalogDestination(view: CatalogView.reports),
          ),
          GoRoute(
            path: '/alerts-local',
            builder: (_, _) => const PermissionScreen(
              permission: 'alerts.view',
              child: CatalogLauncher(view: CatalogView.alerts),
            ),
          ),
          GoRoute(path: '/expiry', redirect: (_, _) => '/products'),
          GoRoute(
            path: '/alerts',
            builder: (_, state) => CatalogDestination(
              view: CatalogView.alerts,
              stockAlerts: state.uri.queryParameters['type'] == 'stock',
            ),
          ),
          GoRoute(
            path: '/team',
            builder: (_, _) =>
                const PermissionScreen(owner: true, child: TeamScreen()),
          ),
          GoRoute(path: '/more', builder: (_, _) => const WorkspaceMore()),
          GoRoute(
            path: '/overview',
            builder: (_, _) => const PermissionScreen(
              permission: 'reports.view',
              child: DashboardScreen(),
            ),
          ),
          GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        ],
      ),
    ],
    errorBuilder: (_, _) =>
        const Scaffold(body: EmptyState('الصفحة غير موجودة')),
  );
  ref.onDispose(router.dispose);
  return router;
});

class CatalogDestination extends ConsumerWidget {
  const CatalogDestination({
    super.key,
    required this.view,
    this.filter = ExpiryFilter.all,
    this.stockAlerts = false,
  });
  final bool stockAlerts;
  final CatalogView view;
  final ExpiryFilter filter;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final advanced = ref.watch(stockToolsProvider);
    final member = ref.watch(memberProvider).requireValue!;
    final permission = switch (view) {
      CatalogView.home =>
        advanced && member.can('reports.view')
            ? 'reports.view'
            : 'products.view',
      CatalogView.products => 'products.view',
      CatalogView.alerts => 'alerts.view',
      CatalogView.reports => advanced ? null : 'reports.view',
    };
    final child = view == CatalogView.alerts
        ? AlertsScreen(key: ValueKey(stockAlerts), initialStock: stockAlerts)
        : advanced
        ? switch (view) {
            CatalogView.home =>
              member.can('reports.view')
                  ? const DashboardScreen()
                  : CatalogLauncher(view: view, filter: filter),
            CatalogView.products => const OrganizedProductsScreen(),
            CatalogView.alerts => const AlertsScreen(),
            CatalogView.reports => const ReportsScreen(),
          }
        : CatalogLauncher(view: view, filter: filter);
    return PermissionScreen(permission: permission, child: child);
  }
}

class ConnectedApp extends ConsumerWidget {
  const ConnectedApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final member = ref.watch(memberProvider).requireValue!;
    final scope = ExpiryScope(
      project: ref.watch(configProvider).supabaseUrl,
      user: member.userId,
      store: member.storeId,
      name: ref.watch(settingsProvider).value?.name ?? 'متجري',
    );
    if (member.can('products.view')) {
      ref.watch(catalogSyncProvider(scope));
    }
    ref.listen(pushErrorsProvider, (_, next) {
      if (next is AsyncData<String>) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(next.value)));
      }
    });
    ref.listen(changesProvider, (_, next) {
      if (next is AsyncData<DateTime>) {
        invalidateStore(ref);
        if (member.can('products.view')) {
          unawaited(ref.read(catalogSyncProvider(scope).notifier).sync());
        }
        ref.invalidate(hiddenRecordsProvider);
        ref.invalidate(reportRowsProvider);
        ref.invalidate(recentActivityProvider);
      }
    });
    ref.listen(notificationRouteProvider, (_, route) {
      if (route != null) {
        router.go(route);
        ref.read(notificationRouteProvider.notifier).clear();
      }
    });
    ref.watch(pushStatusProvider);
    return Router.withConfig(config: router);
  }
}

class PermissionScreen extends ConsumerWidget {
  const PermissionScreen({
    super.key,
    this.permission,
    this.owner = false,
    required this.child,
  });
  final String? permission;
  final bool owner;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).value;
    if (member == null ||
        !member.active ||
        (owner && !member.owner) ||
        (permission != null && !member.can(permission!))) {
      return const EmptyState(
        'ليس لديك صلاحية لفتح هذه الصفحة',
        icon: Icons.lock_outline,
      );
    }
    return child;
  }
}

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).requireValue!;
    if (location.startsWith('/products/')) return child;
    final destinations = <({String path, String title, IconData icon})>[
      if (member.can('products.view') || member.can('reports.view'))
        (path: '/dashboard', title: 'الرئيسية', icon: Icons.home_outlined),
      if (member.can('products.view'))
        (
          path: '/products',
          title: 'المنتجات',
          icon: Icons.inventory_2_outlined,
        ),
      if (member.can('sales.create'))
        (path: '/sales', title: 'البيع', icon: Icons.point_of_sale_outlined),
      (path: '/more', title: 'المزيد', icon: Icons.grid_view_outlined),
    ];
    final found = destinations.indexWhere((d) => d.path == location);
    final selected = found < 0 ? destinations.length - 1 : found;
    final titles = {
      '/reports': 'سجل المبيعات والتقارير',
      '/alerts': 'التنبيهات',
      '/team': 'إدارة الموظفين',
      '/settings': 'الإعدادات',
      '/pricing': 'أسعار البيع باليمني',
      '/overview': 'إحصاءات المتجر',
    };
    final title = titles[location] ?? destinations[selected].title;
    final store = ref.watch(settingsProvider).value?.name ?? 'Smart Stock';
    final wide =
        MediaQuery.sizeOf(context).width >= 900 && destinations.length > 1;
    return Scaffold(
      appBar: StockAppBar(
        title: title,
        subtitle: store,
        onBack: found < 0 ? () => context.go('/more') : null,
        actions: [
          IconButton(
            tooltip: 'تحديث البيانات',
            onPressed: () {
              invalidateStore(ref);
              ref.invalidate(hiddenRecordsProvider);
              ref.invalidate(reportRowsProvider);
              ref.invalidate(recentActivityProvider);
              if (member.can('products.view')) {
                final scope = ExpiryScope(
                  project: ref.read(configProvider).supabaseUrl,
                  user: member.userId,
                  store: member.storeId,
                  name: store,
                );
                unawaited(ref.read(catalogSyncProvider(scope).notifier).sync());
              }
            },
            icon: const Icon(Icons.refresh_outlined),
          ),
        ],
      ),
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              labelType: NavigationRailLabelType.all,
              selectedIndex: selected,
              onDestinationSelected: (i) => context.go(destinations[i].path),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    label: Text(d.title),
                  ),
              ],
            ),
          Expanded(
            child: Column(
              children: [
                ReadSyncStrip(location: location),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide || destinations.length < 2
          ? null
          : NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: (i) => context.go(destinations[i].path),
              destinations: [
                for (final d in destinations)
                  NavigationDestination(icon: Icon(d.icon), label: d.title),
              ],
            ),
    );
  }
}
