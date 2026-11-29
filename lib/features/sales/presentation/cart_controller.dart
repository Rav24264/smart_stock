import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/domain/money.dart';
import '../../../core/providers.dart';
import '../../auth/domain/member.dart';
import '../domain/sales_repository.dart';
import '../domain/scanned_sale.dart';

class CartState {
  const CartState({this.lines = const [], this.pending, this.receipt});
  final List<CartLine> lines;
  final PendingSale? pending;
  final String? receipt;
  int get units => lines.fold(0, (sum, line) => sum + line.quantity);
  Money get total => lines.fold(
    Money(0, currency: lines.isEmpty ? 'YER' : lines.first.price.currency),
    (sum, line) => sum + line.total,
  );
}

final cartProvider = AsyncNotifierProvider<CartController, CartState>(
  CartController.new,
);

class CartController extends AsyncNotifier<CartState> {
  Object? _submission;
  int _generation = 0;
  bool get _submitting => _submission != null;
  @override
  Future<CartState> build() async {
    _generation++;
    _submission = null;
    final session = ref.watch(authUserIdProvider);
    final (user, store) = ref.watch(
      memberProvider.select((v) => (v.value?.userId, v.value?.storeId)),
    );
    if (user == null || session != user) return const CartState();
    final pending = await ref.watch(pendingSaleStoreProvider).read(user);
    if (pending != null && (pending.user != user || pending.store != store)) {
      throw StateError(
        'يوجد طلب بيع معلّق لمتجر آخر. راجع المالك قبل المتابعة.',
      );
    }
    return pending == null
        ? const CartState()
        : CartState(lines: pending.lines, pending: pending);
  }

  void add(CartLine line) {
    addMany([line]);
  }

  void addMany(Iterable<CartLine> additions) {
    final cart = state.requireValue;
    if (cart.pending != null || _submitting) {
      throw StateError('أكمل البيع المعلّق أولًا');
    }
    state = AsyncData(CartState(lines: mergeCartLines(cart.lines, additions)));
  }

  void replace(CartLine line) {
    final cart = state.requireValue;
    if (cart.pending != null || _submitting) {
      throw StateError('أكمل البيع المعلّق أولًا');
    }
    if (line.quantity <= 0 || line.quantity > maxSaleQuantity) {
      throw const FormatException('تحقق من الكمية');
    }
    if (!cart.lines.any((l) => l.productId == line.productId)) {
      throw StateError('الصنف لم يعد في السلة');
    }
    if (cart.lines
        .where((l) => l.productId != line.productId)
        .any((l) => l.price.currency != line.price.currency)) {
      throw StateError('حدّث أسعار السلة كاملة أولًا');
    }
    state = AsyncData(
      CartState(
        lines: List.unmodifiable(
          cart.lines.map((l) => l.productId == line.productId ? line : l),
        ),
      ),
    );
  }

  void remove(String id) {
    final cart = state.requireValue;
    if (cart.pending != null || _submitting) {
      throw StateError('أكمل البيع المعلّق أولًا');
    }
    state = AsyncData(
      CartState(lines: cart.lines.where((l) => l.productId != id).toList()),
    );
  }

  void clear() {
    if (state.requireValue.pending != null || _submitting) {
      throw StateError('تحقق من الطلب المعلق قبل حذف السلة');
    }
    state = const AsyncData(CartState());
  }

  Future<String> checkout() async {
    if (_submitting) throw StateError('جارٍ تسجيل البيع');
    final operation = Object();
    final generation = _generation;
    _submission = operation;
    try {
      final member = ref.read(memberProvider).requireValue;
      if (member == null) throw StateError('سجّل الدخول إلى المتجر أولًا');
      _ensureCurrent(generation, member);
      try {
        return await _checkout(generation, member);
      } on PostgrestException catch (e) {
        if (e.code == 'P0002') {
          _ensureCurrent(generation, member);
          await ref.read(pendingSaleStoreProvider).clear(member.userId);
          _ensureCurrent(generation, member);
          state = const AsyncData(CartState());
        }
        rethrow;
      }
    } finally {
      if (identical(_submission, operation)) _submission = null;
    }
  }

  void _ensureCurrent(int generation, Member member) {
    if (!ref.mounted || generation != _generation) {
      throw StateError(
        'تغيّرت جلسة الحساب. راجع الطلب المعلّق بعد تسجيل الدخول.',
      );
    }
    final current = ref.read(memberProvider).value;
    if (ref.read(authUserIdProvider) != member.userId ||
        current?.userId != member.userId ||
        current?.storeId != member.storeId ||
        current?.active != true) {
      throw StateError(
        'تغيّرت جلسة الحساب. راجع الطلب المعلّق بعد تسجيل الدخول.',
      );
    }
  }

  Future<String> _checkout(int generation, Member member) async {
    final cart = state.requireValue;
    if (cart.lines.isEmpty) throw StateError('أضف منتجًا إلى السلة');
    if (!member.can('sales.create')) {
      throw StateError('ليس لديك صلاحية تسجيل المبيعات');
    }
    final repo = ref.read(salesRepositoryProvider);
    final storage = ref.read(pendingSaleStoreProvider);
    final currency = await repo.currency(member.storeId);
    _ensureCurrent(generation, member);
    if (cart.pending != null && cart.pending!.currency != currency) {
      final receipt = await repo.lookup(
        member.storeId,
        cart.pending!.key,
        cart.pending!.lines,
      );
      _ensureCurrent(generation, member);
      await storage.clear(member.userId);
      _ensureCurrent(generation, member);
      state = AsyncData(
        receipt == null
            ? CartState(lines: cart.lines)
            : CartState(receipt: receipt),
      );
      if (receipt != null) return receipt;
      throw StateError(
        'الطلب السابق لم يُسجّل. حدّث أسعار السلة بالريال اليمني قبل إعادة البيع.',
      );
    }
    if (cart.pending == null &&
        cart.lines.any((l) => l.price.currency != currency)) {
      throw StateError('حدّث أسعار السلة بعملة المتجر قبل التأكيد');
    }
    final pending =
        cart.pending ??
        PendingSale(
          key: const Uuid().v4(),
          store: member.storeId,
          user: member.userId,
          lines: cart.lines,
        );
    // Persist BEFORE issuing the request. A transport failure keeps the exact payload.
    await storage.write(pending);
    _ensureCurrent(generation, member);
    state = AsyncData(CartState(lines: pending.lines, pending: pending));
    try {
      final receipt = await SubmitSale(repo)(pending);
      _ensureCurrent(generation, member);
      await storage.clear(member.userId);
      _ensureCurrent(generation, member);
      state = AsyncData(CartState(receipt: receipt));
      ref.invalidate(productsProvider);
      ref.invalidate(batchesProvider);
      ref.invalidate(productBatchesProvider);
      ref.invalidate(dashboardProvider);
      return receipt;
    } on PostgrestException catch (e) {
      // These are definitive transaction rollbacks, so editing the cart is safe.
      if (cart.pending == null &&
          ['P0001', '42501', '23514', '22P02', '23503'].contains(e.code)) {
        _ensureCurrent(generation, member);
        await storage.clear(member.userId);
        _ensureCurrent(generation, member);
        state = AsyncData(CartState(lines: pending.lines));
      }
      rethrow;
    }
  }

  Future<void> refreshPrices() async {
    final cart = state.requireValue;
    if (cart.pending != null || _submitting) {
      throw StateError('تحقق من الطلب المعلّق أولًا');
    }
    final member = ref.read(memberProvider).requireValue!;
    final generation = _generation;
    final currency = await ref
        .read(salesRepositoryProvider)
        .currency(member.storeId);
    _ensureCurrent(generation, member);
    ref.invalidate(productsProvider);
    await ref.read(productsProvider.future);
    _ensureCurrent(generation, member);
    await ref.read(productsProvider.notifier).revalidated;
    _ensureCurrent(generation, member);
    final products = ref.read(productsProvider).requireValue;
    final updated = <CartLine>[];
    for (final l in cart.lines) {
      final p = products.where((p) => p.id == l.productId).firstOrNull;
      if (p == null || !p.pricedFor(currency) || p.status != 'active') {
        throw StateError('المالك يحتاج تحديد السعر الجديد للصنف: ${l.name}');
      }
      updated.add(CartLine.product(p, l.quantity, l.batchId));
    }
    if (state.requireValue.pending != null) {
      throw StateError('تغيّرت حالة السلة. أعد المحاولة');
    }
    if (!identical(state.requireValue.lines, cart.lines)) {
      throw StateError('تغيّرت السلة أثناء التحديث. أعد المحاولة');
    }
    state = AsyncData(CartState(lines: List.unmodifiable(updated)));
  }
}
