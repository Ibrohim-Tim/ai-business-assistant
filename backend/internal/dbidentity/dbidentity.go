// Package dbidentity хранит и проверяет роль базы данных (dev, pilot, rehearsal, prod). Роль лежит в самой базе, поэтому загрузчик настоящих
// клиентов проверяет не строку подключения (localhost бывает туннелем к серверу), а то, что база сама о себе говорит.
package dbidentity

import (
	"errors"
	"fmt"
	"slices"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/models"
)

// Ошибки роли базы. Тексты не содержат строки подключения.
var (
	// ErrNoIdentity — у базы нет записанной роли: загрузчик ничего не пишет.
	ErrNoIdentity = errors.New("dbidentity: у базы нет роли (выполните cmd/dbidentity init)")
	// ErrRoleMismatch — роль базы не та, что ожидает вызывающий.
	ErrRoleMismatch = errors.New("dbidentity: роль базы не совпала с ожидаемой")
	// ErrRoleConflict — у базы уже записана другая роль; команда её не меняет.
	ErrRoleConflict = errors.New("dbidentity: у базы уже записана другая роль")
	// ErrBadRole — роль не из списка.
	ErrBadRole = errors.New("dbidentity: неизвестная роль")
)

// Read возвращает роль базы; ErrNoIdentity, если строки нет.
func Read(db *gorm.DB) (string, error) {
	var rows []models.DBIdentity
	if err := db.Limit(2).Find(&rows).Error; err != nil {
		return "", err
	}
	switch len(rows) {
	case 0:
		return "", ErrNoIdentity
	case 1:
		return rows[0].Role, nil
	}
	return "", errors.New("dbidentity: в базе больше одной строки роли")
}

// Init записывает роль пустой базе. Повтор с той же ролью ничего не меняет (created == false), другая роль у базы с ролью это ErrRoleConflict.
func Init(db *gorm.DB, role string) (created bool, err error) {
	if !slices.Contains(models.DBRoles, role) {
		return false, fmt.Errorf("%w: %q", ErrBadRole, role)
	}
	err = db.Transaction(func(tx *gorm.DB) error {
		res := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.DBIdentity{ID: 1, Role: role})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 1 {
			created = true
			return nil
		}
		have, err := Read(tx)
		if err != nil {
			return err
		}
		if have != role {
			return fmt.Errorf("%w: %s", ErrRoleConflict, have)
		}
		return nil
	})
	return created, err
}

// Require проверяет, что база имеет ожидаемую роль. Пустая роль в ожидании это ошибка вызывающего, а не «любая».
func Require(db *gorm.DB, expected string) error {
	if !slices.Contains(models.DBRoles, expected) {
		return fmt.Errorf("%w: %q", ErrBadRole, expected)
	}
	have, err := Read(db)
	if err != nil {
		return err
	}
	if have != expected {
		return fmt.Errorf("%w: у базы роль %q, ожидалась %q", ErrRoleMismatch, have, expected)
	}
	return nil
}
