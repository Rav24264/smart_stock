class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.publishableKey,
    this.firebaseEnabled = false,
  });
  final String supabaseUrl;
  final String publishableKey;
  final bool firebaseEnabled;
  factory AppConfig.environment() => const AppConfig(
    supabaseUrl: String.fromEnvironment(
      'SUPABASE_URL',
      defaultValue: 'https://vlfempihesgiotjmjxlm.supabase.co',
    ),
    publishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
    firebaseEnabled: bool.fromEnvironment('FIREBASE_ENABLED'),
  );
  bool get configured =>
      Uri.tryParse(supabaseUrl)?.scheme == 'https' && publishableKey.isNotEmpty;
}
