# storesales: отчёты «Продажи товаров» магазинной базы

Проект и решения владельца: `docs/design/store-sales-loader.md`. Здесь только выдуманные данные и разбор структуры; настоящих значений в репозитории нет.

- `gen_synthetic.py`: генератор синтетических файлов двух раскладок (A и Б) в двух детализациях (по позициям и только по дням), с заведомо сломанными тождествами для тестов разборщика.
- `test_gen_synthetic.py`: проверка формы файлов и их тождеств независимым чтением ячеек.

## Тесты

```
~/.venvs/profile1c/bin/python -m unittest discover -s backend/tools/storesales -p 'test_*.py'     # нужен openpyxl, как у profile1c
```

Мутации: `python3 backend/tools/mutation/mutate.py backend/tools/mutation/specs/storesales_gen.json`. Тесты идут в задании `pytools` CI и в шаге `pyxlsx` `scripts/ci_local`.
