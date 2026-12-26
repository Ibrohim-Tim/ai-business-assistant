package models

// AllModels возвращает все модели для AutoMigrate, в порядке FK-зависимостей
// (Client первым — родитель для всех остальных).
func AllModels() []interface{} {
	return []interface{}{
		&Client{},
		&ActivationCode{},
		&AuthToken{},
		&BalanceSnapshot{},
		&Receivable{},
		&Payable{},
		&Income{},
		&Expense{},
		&Deadline{},
		&CashWithdrawal{},
		&ExpenseFix{},
		&ExpenseRule{},
		&FindingState{},
		&DataFact{},
		&ClientConsent{},
		&DebtTerm{},
		&DebtHistory{},
		&TaxProfile{},
		&TaxProfilePeriod{},
		&ClientProfile{},
		&Store{},
		&Department{},
		&Employee{},
		&IncomeAllocation{},
		&ExpenseAllocation{},
		&DataSource{},
		&SalesDaily{},
		&SalesExclusion{},
		&RegisterBinding{},
		&ShiftSource{},
		&ShiftDaily{},
		&StoreMarginDay{},
		&ExpenseCategorySetting{},
		&DBIdentity{},
		&LoadRun{},
	}
}
