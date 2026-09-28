package security

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
)

// codeAlphabet — без похожих символов (0/O, 1/I), удобно для ручного ввода.
const codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

// GenerateAccessCode генерирует код доступа вида XXXX-XXXX-XXXX.
func GenerateAccessCode() (string, error) {
	const groups = 3
	const groupLen = 4

	out := make([]byte, 0, groups*groupLen+groups-1)
	for g := 0; g < groups; g++ {
		if g > 0 {
			out = append(out, '-')
		}
		chars, err := randomAlphabetChars(groupLen)
		if err != nil {
			return "", err
		}
		out = append(out, chars...)
	}
	return string(out), nil
}

func randomAlphabetChars(n int) ([]byte, error) {
	idx := make([]byte, n)
	if _, err := rand.Read(idx); err != nil {
		return nil, err
	}
	out := make([]byte, n)
	for i, b := range idx {
		out[i] = codeAlphabet[int(b)%len(codeAlphabet)]
	}
	return out, nil
}

// GenerateAuthToken генерирует bearer-токен: 32 случайных байта (256 бит
// энтропии) в base64 URL-safe без padding.
func GenerateAuthToken() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

// Hash считает HMAC-SHA256(pepper, value) в hex. Используется и для кода
// доступа, и для токена — общая функция, единообразный indexed lookup по
// хэшу без bcrypt (bcrypt из-за соли не даёт детерминированный хэш для
// прямого поиска WHERE hash = ?).
func Hash(value, pepper string) string {
	mac := hmac.New(sha256.New, []byte(pepper))
	mac.Write([]byte(value))
	return hex.EncodeToString(mac.Sum(nil))
}
