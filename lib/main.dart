import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/bootstrap_app.dart';
import 'core/config/app_config.dart';
import 'core/network/bounded_client.dart';
import 'core/providers.dart';
import 'features/notifications/data/firebase_push_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.environment();
  Future<void> initialize() async {
    if (config.configured) {
      await Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.publishableKey,
        httpClient: BoundedClient(http.Client()),
      );
    }
    if (config.firebaseEnabled) {
      try {
        await Firebase.initializeApp().timeout(const Duration(seconds: 8));
        FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      } catch (_) {
        /* Settings reports unavailable notification initialization. */
      }
    }
  }

  runApp(
    ProviderScope(
      overrides: [configProvider.overrideWithValue(config)],
      child: BootstrapApp(initialize: initialize),
    ),
  );
}
