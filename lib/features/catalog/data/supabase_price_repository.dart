import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/domain/money.dart';
import '../domain/price_repository.dart';

class SupabasePriceRepository implements PriceRepository {
  SupabasePriceRepository(this.client);
  final SupabaseClient client;
  @override
  Future<void> setYemeniPrice(String store, String product, Money price) async {
    if (price.currency != 'YER' || price.cents < 0) {
      throw const FormatException('أدخل السعر بالريال اليمني');
    }
    await client
        .rpc(
          'set_product_price_yer',
          params: {
            'p_store': store,
            'p_product': product,
            'p_price': price.decimal,
          },
        )
        .timeout(const Duration(seconds: 15));
  }
}
