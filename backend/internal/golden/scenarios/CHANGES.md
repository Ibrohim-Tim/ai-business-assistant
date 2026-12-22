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

## 2026-12-22
- Изменения: добавлен usn_income_vat_cards/expected.json (e12bcbcd); добавлен usn_income_vat_cards/ledger.jsonl (fe19f5d1); добавлен usn_income_vat_cards/recon_report.md (137c78f6); добавлен usn_income_vat_cards/scenario.json (4efb8501)
- Причина: Новый сценарий usn_income_vat_cards: НДС плательщика вычитается из дохода УСН, доход по картам на дату поступления на счёт; числа посчитаны скриптом по правилам, не кодом продукта
- Манифест: sha256 02c5f7bd2a8b0c2a3f2e3b619058fa35193e9f38ec5d2d4c2dc51f4096385391

## 2026-12-22
- Изменения: изменён usn_income_vat_cards/ledger.jsonl (fe19f5d1 → 787463b6); изменён usn_income_vat_cards/recon_report.md (137c78f6 → 127fab0b); изменён usn_income_vat_cards/scenario.json (4efb8501 → 315f0340)
- Причина: Сценарий usn_income_vat_cards: помесячное закрытие счёта 90 с НДС и дата данных 31 декабря через cutoff, чтобы контроль после загрузки сошёлся
- Манифест: sha256 4b2de8c7b06693d53b12964a667bba29fe27e0d127419c9262c60c44ab061ba2

## 2026-12-22
- Изменения: изменён usn_income_vat_cards/scenario.json (315f0340 → 87c7ae0a)
- Причина: Клиент сценария usn_income_vat_cards назван Клиент Б (эталон): имя клиента уникально в схеме, два полных сценария с одним именем не запускались
- Манифест: sha256 5f04883f3d655935fd2ba59eb1f7f8c637844026f17807443efab845cb805f1f

