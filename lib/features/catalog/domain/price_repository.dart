import '../../../core/domain/money.dart';

abstract interface class PriceRepository {
  Future<void> setYemeniPrice(String store, String product, Money price);
}
