package security

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"strings"
	"unicode"
)

// codeAlphabet — без похожих символов (0/O, 1/I), удобно для ручного ввода.
const codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

// GenerateActivationCode генерирует код активации вида XXXX-XXXX-XXXX: 12 символов алфавита из 32,
// около 60 бит.
func GenerateActivationCode() (string, error) {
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

// NormalizeActivationCode приводит введённый код к виду, по которому считается хэш: без дефисов и любых
// пробельных символов, в верхнем регистре. Код с дефисами и без, в любом регистре и с пробелами даёт
// один и тот же результат. Регистр меняется только у ASCII-букв: strings.ToUpper превратил бы «ſ» (U+017F)
// в S, а «ı» (U+0131) в I, и посторонние символы прошли бы как код; здесь они остаются как есть и отвергаются
// проверкой формата.
func NormalizeActivationCode(code string) string {
	var b strings.Builder
	for _, r := range code {
		if r == '-' || unicode.IsSpace(r) {
			continue
		}
		if r >= 'a' && r <= 'z' {
			r -= 'a' - 'A'
		}
		b.WriteRune(r)
	}
	return b.String()
}

// IsValidActivationCode — нормализованный код (NormalizeActivationCode) имеет вид, который выдаёт
// GenerateActivationCode: ровно 12 символов алфавита. Другое выдано быть не могло, и такой код можно
// отвергнуть, не обращаясь к базе.
func IsValidActivationCode(normalized string) bool {
	if len(normalized) != 12 {
		return false
	}
	for i := 0; i < len(normalized); i++ {
		if strings.IndexByte(codeAlphabet, normalized[i]) < 0 {
			return false
		}
	}
	return true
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
// активации, и для токена — общая функция, единообразный indexed lookup по
// хэшу без bcrypt (bcrypt из-за соли не даёт детерминированный хэш для
// прямого поиска WHERE hash = ?).
func Hash(value, pepper string) string {
	mac := hmac.New(sha256.New, []byte(pepper))
	mac.Write([]byte(value))
	return hex.EncodeToString(mac.Sum(nil))
}
