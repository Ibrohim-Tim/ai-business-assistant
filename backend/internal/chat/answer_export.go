package chat

import "assistant-backend/internal/reports"

// ActualPeriod — фактический период отчёта словами, как в заголовках ответов чата: «с 1 по 29 сентября», «за август 2026».
// Нужен пакету chatllm (инструменты сравнения периодов), чтобы подписи совпадали с остальными ответами.
func ActualPeriod(v reports.PeriodView) string { return newBuilder().actualPeriod(v) }

// PeriodWords — период словами по ключу роутера: «за этот месяц», «за прошлый месяц», «за август 2026».
func PeriodWords(key string) string { return newBuilder().periodWords(key) }
