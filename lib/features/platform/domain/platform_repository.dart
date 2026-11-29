import '../../auth/domain/registration.dart';
import 'admin_store.dart';

abstract interface class PlatformRepository {
  Future<List<StoreApplication>> applications();
  Future<List<AdminStore>> stores();
  Future<void> setStoreActive(String store, {required bool active});
  Future<String> beginStorePurge(String store, String confirmation);
  Future<StorePurgeProgress> continueStorePurge(String job);
  Future<void> review(
    String application, {
    required bool approve,
    String? reason,
  });
}
