import 'package:http/http.dart' as http;

import '../core/network/api_client.dart';
import '../features/auth/bloc/auth_cubit.dart';

/// HTTP-клиент приложения с хуками сессии: `401` сбрасывает сессию, `403 subscription_inactive` ведёт на «Оплату истекла»,
/// `503 subscription_unavailable` на «Нет связи». Токен клиент берёт у сессии. Единственное место сборки (им пользуются
/// `main.dart` и сквозной тест `subscription_flow_test.dart`), поэтому проводку хуков проверяет тест, а не только запуск.
/// [auth] вызывается лениво: клиент нужен самой сессии (`AuthApi`), и она создаётся позже.
ApiClient buildSessionClient({
  required Uri baseUrl,
  required http.Client httpClient,
  required AuthCubit Function() auth,
}) => ApiClient(
  baseUrl: baseUrl,
  httpClient: httpClient,
  readToken: () => auth().token,
  onUnauthorized: () => auth().sessionExpired(),
  onSubscriptionInactive: () => auth().subscriptionInactive(),
  onSubscriptionUnavailable: () => auth().subscriptionUnavailable(),
);
