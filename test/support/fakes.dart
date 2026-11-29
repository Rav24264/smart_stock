import 'package:smart_stock/features/records/domain/record_actions.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/features/auth/domain/auth_repository.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/auth/domain/registration.dart';
import 'package:smart_stock/features/catalog/domain/catalog_repository.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/reports/domain/report_repository.dart';

const testMember = Member(
  id: 'member',
  storeId: 'store',
  userId: 'user',
  name: 'مالك المتجر',
  email: 'owner@example.test',
  owner: true,
  active: true,
  permissions: {},
);
const testProduct = Product(
  id: 'product',
  barcode: '628001',
  name: 'حليب',
  price: Money(425),
  minimumStock: 5,
  status: 'active',
);

class FakeAuth implements AuthRepository {
  FakeAuth({this.member = testMember, this.signedIn = true});
  Member? member;
  bool signedIn;
  bool failLogin = false;
  AccountStatus status = const AccountStatus();
  OwnerRegistration? registration;
  @override
  Future<AccountStatus> accountStatus() async => AccountStatus(
    userId: currentUserId,
    platformAdmin: status.platformAdmin,
    application: status.application,
  );
  @override
  Future<void> registerStore(OwnerRegistration value) async {
    value.validate();
    registration = value;
  }

  final signals = StreamController<AuthSignal>.broadcast();
  @override
  String? get currentUserId => signedIn ? 'user' : null;
  @override
  Future<Member?> currentMember() async => signedIn ? member : null;
  @override
  Stream<AuthSignal> watchAuth() => signals.stream;
  @override
  Future<void> login(String email, String password) async {
    if (failLogin) throw StateError('تعذر الدخول');
    signedIn = true;
    signals.add(const AuthSignal('user'));
  }

  @override
  Future<void> logout() async {
    signedIn = false;
    signals.add(const AuthSignal(null));
  }

  @override
  Future<void> recover(String email) async {}
  @override
  Future<void> setPassword(String password) async {}
}

class FakeCatalog implements CatalogRepository {
  final items = <Product>[testProduct];
  final stock = <Batch>[];
  bool fail = false;
  @override
  Future<List<Product>> products(String store) async {
    if (fail) throw StateError('فشل التحميل');
    return List.of(items);
  }

  @override
  Future<List<Batch>> batches(String store, {String? product}) async =>
      stock.where((b) => product == null || product == b.productId).toList();
  @override
  Future<String> save(
    String store,
    ProductDraft draft, {
    String? product,
  }) async {
    draft.validate();
    final id = product ?? 'product-${items.length}';
    items.removeWhere((p) => p.id == id);
    items.add(
      Product(
        id: id,
        name: draft.name,
        barcode: draft.barcode,
        price: draft.price,
        minimumStock: draft.minimumStock,
        status: draft.status,
      ),
    );
    return id;
  }

  @override
  Future<void> addBatch(
    String store,
    String product,
    int quantity,
    DateTime expiration,
    String? supplier, {
    DateTime? production,
    String notes = '',
  }) async {
    stock.add(
      Batch(
        id: 'batch-${stock.length}',
        productId: product,
        productName: 'حليب',
        expiration: expiration,
        received: quantity,
        remaining: quantity,
      ),
    );
  }

  @override
  Future<void> adjust(
    String store,
    String batch,
    int delta,
    String kind,
    String reason,
  ) async {}
  @override
  Future<String> uploadImage(
    String store,
    Uint8List bytes,
    String extension,
  ) async => 'store/image.png';
  @override
  Stream<void> watchChanges(String store) => const Stream.empty();
}

class MemoryPending implements PendingSaleStore {
  PendingSale? value;
  bool failWrite = false;
  @override
  Future<PendingSale?> read(String user) async =>
      value?.user == user ? value : null;
  @override
  Future<void> write(PendingSale sale) async {
    if (failWrite) throw StateError('storage failure');
    value = sale;
  }

  @override
  Future<void> clear(String user) async {
    value = null;
  }
}

class FakeSales implements SalesRepository {
  String storeCurrency = 'SAR';
  String? knownReceipt;
  @override
  Future<String> currency(String store) async => storeCurrency;
  @override
  Future<String?> lookup(
    String store,
    String key,
    List<CartLine> lines,
  ) async => knownReceipt;
  Object? error;
  final keys = <String>[];
  final requests = <List<CartLine>>[];
  Future<void>? wait;
  @override
  Future<String> submit(String store, String key, List<CartLine> lines) async {
    keys.add(key);
    requests.add(lines);
    if (wait != null) await wait;
    if (error != null) throw error!;
    return 'receipt-1';
  }
}

class FakeReports implements ReportRepository {
  @override
  Future<DashboardData> dashboard(String store) async => const DashboardData({
    'products': 1,
    'stock': 20,
    'today_sales': 42.5,
    'daily_sales': [],
  });
  @override
  Future<List<Map<String, dynamic>>> sales(
    String store,
    DateTime from,
    DateTime to,
  ) async => [];
  @override
  Future<List<Map<String, dynamic>>> movements(
    String store,
    DateTime from,
    DateTime to, {
    bool wasteOnly = false,
  }) async => [];
  @override
  Future<List<Map<String, dynamic>>> audit(
    String store,
    DateTime from,
    DateTime to,
  ) async => [];
  @override
  Future<List<Map<String, dynamic>>> alerts(String store) async => [];
}

class FakeRecordActions implements RecordActions {
  final calls = <String>[];
  @override
  Future<void> setDeleted(
    String store,
    String kind,
    String id, {
    bool deleted = true,
    String reason = '',
  }) async {
    calls.add('$kind:$id:$deleted');
  }

  @override
  Future<void> voidSale(String store, String id, String reason) async {
    calls.add('sale:$id:$reason');
  }

  @override
  Future<Set<String>> hidden(String store) async => {};
}
