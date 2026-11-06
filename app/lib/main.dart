import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app/app.dart';
import 'app/config_error_screen.dart';
import 'core/config/api_config.dart';
import 'core/network/api_client.dart';
import 'core/storage/install_marker.dart';
import 'core/storage/token_store.dart';
import 'features/auth/bloc/auth_cubit.dart';
import 'features/auth/data/auth_api.dart';
import 'features/auth/data/biometrics.dart';
import 'features/overview/data/overview_api.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final ApiConfig config;
  try {
    config = ApiConfig.fromEnvironment();
  } on ApiConfigException catch (e) {
    runApp(ConfigErrorApp(problem: e.problem));
    return;
  }

  late final AuthCubit auth;
  final client = ApiClient(
    baseUrl: config.baseUrl,
    httpClient: http.Client(),
    readToken: () => auth.token,
    onUnauthorized: () => auth.sessionExpired(),
  );
  auth = AuthCubit(
    tokens: SecureTokenStore(),
    marker: PreferencesInstallMarker(),
    biometrics: LocalAuthBiometrics(),
    api: AuthApi(client),
  );

  runApp(AssistantApp(auth: auth, overview: OverviewApi(client)));
  auth.start();
}
