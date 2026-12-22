# Журнал изменений эталонных сценариев

Запись добавляет только `python3 scripts/golden_check.py update --reason "…"`; вручную не править.

## 2026-12-22
- Изменения: добавлен cash_and_in_transit/scenario.json (29e51aaa); добавлен closed_month_revision/scenario.json (6f97c8a8); добавлен future_accrual_profit_and_vat_groups/scenario.json (2b7a18be); добавлен multi_store_total/scenario.json (c370a589); добавлен receivables_with_terms/scenario.json (016f9058); добавлен reload_same_data/scenario.json (7435efd9); добавлен usn_income_expense_min_tax/scenario.json (d1e200aa); добавлен usn_income_rate_change/expected.json (ac1820b0); добавлен usn_income_rate_change/ledger.jsonl (4e1ff12f); добавлен usn_income_rate_change/recon_report.md (71d86c9c); добавлен usn_income_rate_change/scenario.json (416572f4)
- Причина: первый набор эталонов: сценарий УСН «доходы» и заготовки
- Манифест: sha256 4c5de7de5effe3ed688eef287ad18e0470e2916c73809620b4c702a440b20fb8

## 2026-12-22
- Изменения: изменён usn_income_rate_change/expected.json (ac1820b0 → f029407d); изменён usn_income_rate_change/scenario.json (416572f4 → 9a6d5e20)
- Причина: правило налога исправлено: ставка на конец периода применяется ко всему нарастающему доходу (налоговый период год, ст. 346.19 и 346.21 НК РФ), авансы прошлых кварталов засчитываются, а не пересчитываются; изменились налог девяти месяцев и года и аванс девяти месяцев, добавлены проверки переплаты авансов
- Манифест: sha256 3ed0cf6222c62d4839564ebc0b6c7c5bea376b154d172bc4bf51f137ddb24c13

