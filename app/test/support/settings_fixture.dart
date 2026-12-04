import 'package:app/features/auth/data/auth_api.dart' show ClientSettings;
import 'package:app/features/settings/data/settings_api.dart';
import 'package:mocktail/mocktail.dart';

class MockSettingsApi extends Mock implements SettingsApi {}

const CloudConsent consentOff = CloudConsent(
  given: false,
  requiredVersion: cloudConsentTextVersion,
);
const CloudConsent consentOn = CloudConsent(
  given: true,
  requiredVersion: cloudConsentTextVersion,
);

/// Фальшивый `SettingsApi`: согласие хранится в памяти, как на сервере.
class SettingsFixture {
  SettingsFixture({CloudConsent initial = consentOff}) : consent = initial {
    when(api.loadCloudConsent).thenAnswer((_) async => consent);
    when(() => api.setCloudConsent(given: any(named: 'given')))
        .thenAnswer((i) async {
          final given = i.namedArguments[#given] as bool;
          sets.add(given);
          consent = CloudConsent(
            given: given,
            requiredVersion: consent.requiredVersion,
          );
          return consent;
        });
    when(
      () => api.setPaymentTerms(
        suppliersDays: any(named: 'suppliersDays'),
        customersDays: any(named: 'customersDays'),
      ),
    ).thenAnswer((i) async {
      final s = i.namedArguments[#suppliersDays] as int?;
      final c = i.namedArguments[#customersDays] as int?;
      terms.add((s, c));
      return ClientSettings(
        paymentTermSuppliersDays: s ?? 14,
        paymentTermCustomersDays: c ?? 14,
      );
    });
  }

  /// Срок оплаты, отправленный в настройки: (поставщики, покупатели), `null` — поле не отправлено.
  final List<(int?, int?)> terms = [];

  void termsThrow(Object error) => when(
    () => api.setPaymentTerms(
      suppliersDays: any(named: 'suppliersDays'),
      customersDays: any(named: 'customersDays'),
    ),
  ).thenAnswer((_) async => throw error);

  final MockSettingsApi api = MockSettingsApi();
  CloudConsent consent;

  /// Значения, с которыми давали и отзывали согласие.
  final List<bool> sets = [];

  void loadThrows(Object error) =>
      when(api.loadCloudConsent).thenAnswer((_) async => throw error);

  void setThrows(Object error) =>
      when(() => api.setCloudConsent(given: any(named: 'given')))
          .thenAnswer((_) async => throw error);
}
