import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/install_marker.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:mocktail/mocktail.dart';

class MockTokens extends Mock implements TokenStore {}

class MockMarker extends Mock implements InstallMarker {}

class MockBiometrics extends Mock implements Biometrics {}

class MockAuthApi extends Mock implements AuthApi {}

const ClientProfile testProfile = ClientProfile(
  name: 'ООО Ромашка',
  industry: 'Розница',
);

/// Выдуманные реквизиты оплаты (настоящих в тестах нет).
const PaymentInfo testPayment = PaymentInfo(
  sbpPhone: '+7 900 000-00-00',
  amountRub: 15000,
  supportContact: '@support_example',
);

/// Профиль с подпиской в статусе [status] и датой «оплачено до» (по умолчанию 28 октября 2026).
ClientProfile profileWith(
  SubscriptionStatus status, {
  PaymentInfo payment = testPayment,
  CalendarDate? paidUntil,
}) => ClientProfile(
  name: 'ООО Ромашка',
  industry: 'Розница',
  subscription: SubscriptionInfo(
    status: status,
    paidUntil: paidUntil ?? CalendarDate(2026, 10, 28),
  ),
  payment: payment,
);

const String storedToken = 'stored-token';
const String newToken = 'new-token';

final ActivatedSession testSession = ActivatedSession(
  token: newToken,
  clientId: 'client-1',
  expiresAt: DateTime.utc(2027),
);

/// Набор моков с разумными умолчаниями: не первый запуск, токен в Keychain, Face ID проходит, сервер отвечает.
class AuthFixture {
  AuthFixture({String? stored = storedToken, bool firstRun = false}) {
    when(() => marker.isSet()).thenAnswer((_) async => !firstRun);
    when(() => marker.set()).thenAnswer((_) async {});
    when(() => tokens.read()).thenAnswer((_) async => stored);
    when(() => tokens.write(any())).thenAnswer((_) async {});
    when(() => tokens.delete()).thenAnswer((_) async {});
    when(() => biometrics.authenticate(reason: any(named: 'reason')))
        .thenAnswer((_) async => UnlockResult.success);
    when(() => biometrics.isDeviceSupported()).thenAnswer((_) async => true);
    when(() => api.me()).thenAnswer((_) async => testProfile);
    when(() => api.logout()).thenAnswer((_) async {});
    when(
      () => api.activate(
        code: any(named: 'code'),
        deviceLabel: any(named: 'deviceLabel'),
      ),
    ).thenAnswer((_) async => testSession);
  }

  final MockTokens tokens = MockTokens();
  final MockMarker marker = MockMarker();
  final MockBiometrics biometrics = MockBiometrics();
  final MockAuthApi api = MockAuthApi();

  DateTime now = DateTime.utc(2026, 11, 3, 12);

  AuthCubit cubit({AuthApi? realApi}) => AuthCubit(
    tokens: tokens,
    marker: marker,
    biometrics: biometrics,
    api: realApi ?? api,
    clock: () => now,
  );

  void faceIdReturns(List<UnlockResult> results) {
    var i = 0;
    when(() => biometrics.authenticate(reason: any(named: 'reason')))
        .thenAnswer(
          (_) async => results[i < results.length ? i++ : results.length - 1],
        );
  }

  void meReturns(ClientProfile profile) =>
      when(() => api.me()).thenAnswer((_) async => profile);

  void meThrows(ApiException error) =>
      when(() => api.me()).thenAnswer((_) async => throw error);
}
