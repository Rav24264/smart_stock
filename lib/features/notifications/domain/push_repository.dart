class PushStatus {
  const PushStatus({required this.enabled, required this.message});
  final bool enabled;
  final String message;
}

abstract interface class PushRepository {
  Stream<String> get errors;
  Future<PushStatus> start(void Function(String route) onOpen);
  Future<void> unregister();
  Future<void> dispose();
}
