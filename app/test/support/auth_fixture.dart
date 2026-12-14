import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/install_marker.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:mocktail/mocktail.dart';

import 'fake_first_name_store.dart';
import 'fake_pin_hasher.dart';
import 'fake_pin_store.dart';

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

/// Выдуманный код входа тестов (не простой: не одинаковые и не подряд).
const String testPin = '48215';

/// Другой верный по формату код.
const String otherPin = '73190';

/// Неверный по отношению к [testPin], но верный по формату.
const String wrongPin = '26047';

const String storedToken = 'stored-token';
const String newToken = 'new-token';

final ActivatedSession testSession = ActivatedSession(
  token: newToken,
  clientId: 'client-1',
  expiresAt: DateTime.utc(2027),
);

/// Набор моков с разумными умолчаниями: не первый запуск, токен в Keychain, код входа создан ([testPin]) и Face ID включён и
/// проходит, сервер отвечает. Биометрии для предложения при первом входе в телефоне «нет» (`canUseFaceId` — ложь): включить её
/// в тесте предложения.
class AuthFixture {
  AuthFixture({
    String? stored = storedToken,
    bool firstRun = false,
    bool withPin = true,
    bool faceId = true,
    int failures = 0,
    bool hasTaxProfile = false,
  }) {
    if (withPin) {
      pins
        ..record = hasher.recordFor(testPin)
        ..failures = failures
        ..faceId = faceId;
    }
    when(() => biometrics.canUseFaceId()).thenAnswer((_) async => false);
    when(() => marker.isSet()).thenAnswer((_) async => !firstRun);
    when(() => marker.set()).thenAnswer((_) async {});
    // Keychain с памятью: стёртый токен больше не читается, записанный читается (иначе «токен остался» после стирания выдавало бы мок)
    var inKeychain = stored;
    when(() => tokens.read()).thenAnswer((_) async => inKeychain);
    when(() => tokens.write(any())).thenAnswer((i) async {
      inKeychain = i.positionalArguments[0] as String;
    });
    when(() => tokens.delete()).thenAnswer((_) async {
      inKeychain = null;
    });
    when(() => biometrics.authenticate(reason: any(named: 'reason')))
        .thenAnswer((_) async => UnlockResult.success);
    when(() => api.me()).thenAnswer(
      (_) async => hasTaxProfile
          ? const ClientProfile(
              name: 'ООО Ромашка',
              industry: 'Розница',
              hasTaxProfile: true,
            )
          : testProfile,
    );
    when(() => api.logout()).thenAnswer((_) async {});
    when(() => api.revokeToken(any())).thenAnswer((_) async {});
    when(
      () => api.activate(
        code: any(named: 'code'),
        deviceLabel: any(named: 'deviceLabel'),
      ),
    ).thenAnswer((_) async => testSession);
  }

  final MockTokens tokens = MockTokens();

  /// Имя собственника «в Keychain»: настоящее поддельное хранилище, а не мок (сбои включаются полями).
  final FakeFirstNameStore names = FakeFirstNameStore();
  final FakePinStore pins = FakePinStore();
  final FakePinHasher hasher = FakePinHasher();
  final MockMarker marker = MockMarker();
  final MockBiometrics biometrics = MockBiometrics();
  final MockAuthApi api = MockAuthApi();

  DateTime now = DateTime.utc(2026, 11, 3, 12);

  AuthCubit cubit({AuthApi? realApi, Duration? relockAfter}) => AuthCubit(
    tokens: tokens,
    names: names,
    marker: marker,
    pins: pins,
    hasher: hasher,
    biometrics: biometrics,
    api: realApi ?? api,
    clock: () => now,
    relockAfter: relockAfter,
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

/// Первый вход после активации: придумывает код [testPin], повторяет его и отказывается от Face ID, если его предложили ([faceId]
/// включает его: тогда в тесте `canUseFaceId` должен отвечать «да», а запрос Face ID — успехом). Без
/// биометрии в телефоне (умолчание фикстуры) после повтора кода сразу идёт загрузка профиля.
Future<void> completePinSetup(
  AuthCubit cubit, {
  String pin = testPin,
  bool faceId = false,
}) async {
  cubit.submitNewPin(pin);
  await cubit.confirmPin(pin);
  if (cubit.state is AuthOfferingFaceId) {
    await (faceId ? cubit.enableFaceId() : cubit.skipFaceId());
  }
}

/// Активация и весь первый вход: [AuthCubit.activate], затем [completePinSetup]. Для тестов, которым нужен вход до «Обзора».
Future<ActivationOutcome> activateFully(
  AuthCubit cubit, {
  required String code,
  required String deviceLabel,
  bool faceId = false,
}) async {
  final outcome = await cubit.activate(code: code, deviceLabel: deviceLabel);
  if (outcome == ActivationOutcome.success) {
    await completePinSetup(cubit, faceId: faceId);
  }
  return outcome;
}

/// Холодный старт со включённым Face ID, как его ведёт слой приветствия: `start`, затем запрос Face ID (`unlockWithFaceId`). Сам Cubit
/// Face ID при старте больше не запускает (с этапа 8Б это делает слой, когда приветствие показано и сцена активна).
extension StartUnlocked on AuthCubit {
  Future<void> startUnlocked() async {
    await start();
    await unlockWithFaceId();
  }
}
