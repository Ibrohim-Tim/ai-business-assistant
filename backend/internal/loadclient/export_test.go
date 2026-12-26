package loadclient

// VerifySalesForTest открывает контроль записи продаж для прямой проверки в тестах: в здоровой записи он не срабатывает, поэтому без прямого
// вызова мутации его условий не отличить от рабочего кода.
var VerifySalesForTest = verifySales

// PercentChangeForTest — расчёт процента изменения суммы дня.
var PercentChangeForTest = percentChange

// VerifyShiftsForTest открывает контроль записи смен для прямой проверки в тестах (см. VerifySalesForTest).
var VerifyShiftsForTest = verifyShifts
