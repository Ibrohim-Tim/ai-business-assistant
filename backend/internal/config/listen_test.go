package config

import (
	"net"
	"os"
	"strings"
	"testing"
)

// loadListen загружает конфигурацию с заданными LISTEN_HOST и PORT (пустая строка — переменная не задана).
func loadListen(t *testing.T, host, port string) (Config, error) {
	t.Helper()
	setEnv(t, nil)
	t.Setenv("LISTEN_HOST", host)
	t.Setenv("PORT", port)
	return Load()
}

// Без настроек сервер слушает только этот компьютер на порту 8080.
func TestListenDefaultsToLoopback(t *testing.T) {
	cfg, err := loadListen(t, "", "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.ListenHost != "127.0.0.1" || cfg.Addr() != "127.0.0.1:8080" {
		t.Errorf("по умолчанию ожидался 127.0.0.1:8080, получено host=%q addr=%q", cfg.ListenHost, cfg.Addr())
	}
	if cfg.ListensBeyondLoopback() {
		t.Error("по умолчанию сервер не должен слушать шире loopback")
	}
	if DefaultListenHost != "127.0.0.1" {
		t.Errorf("DefaultListenHost = %q", DefaultListenHost)
	}
}

func TestListenHostAndPort(t *testing.T) {
	cases := []struct {
		name, host, port string
		wantHost, addr   string
		beyond           bool
	}{
		{"пустое значение", "", "", "127.0.0.1", "127.0.0.1:8080", false},
		{"одни пробелы", "   ", "", "127.0.0.1", "127.0.0.1:8080", false},
		{"явный loopback", "127.0.0.1", "", "127.0.0.1", "127.0.0.1:8080", false},
		{"пробелы вокруг адреса убираются", " 0.0.0.0 ", "", "0.0.0.0", "0.0.0.0:8080", true},
		{"все интерфейсы IPv4", "0.0.0.0", "9090", "0.0.0.0", "0.0.0.0:9090", true},
		{"другой адрес loopback-сети", "127.0.0.2", "", "127.0.0.2", "127.0.0.2:8080", false},
		{"адрес локальной сети", "192.168.1.5", "", "192.168.1.5", "192.168.1.5:8080", true},
		{"IPv6 loopback в скобках", "::1", "", "::1", "[::1]:8080", false},
		{"IPv6 loopback и свой порт", "::1", "9090", "::1", "[::1]:9090", false},
		{"IPv6 все интерфейсы", "::", "", "::", "[::]:8080", true},
		{"IPv4 в записи IPv6 приводится к IPv4", "::ffff:127.0.0.1", "", "127.0.0.1", "127.0.0.1:8080", false},
		{"заглавные буквы IPv6 приводятся к канону", "FE80::1", "", "fe80::1", "[fe80::1]:8080", true},
		{"свой порт", "", "9090", "127.0.0.1", "127.0.0.1:9090", false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			cfg, err := loadListen(t, c.host, c.port)
			if err != nil {
				t.Fatalf("Load: %v", err)
			}
			if cfg.ListenHost != c.wantHost {
				t.Errorf("ListenHost = %q, ожидалось %q", cfg.ListenHost, c.wantHost)
			}
			if got := cfg.Addr(); got != c.addr {
				t.Errorf("Addr() = %q, ожидалось %q", got, c.addr)
			}
			if got := cfg.ListensBeyondLoopback(); got != c.beyond {
				t.Errorf("ListensBeyondLoopback() = %v, ожидалось %v", got, c.beyond)
			}
		})
	}
}

// Всё, что не IP-адрес, — ошибка старта: имя хоста не разрешается, порт в LISTEN_HOST не принимается.
func TestListenHostRejectsNonIP(t *testing.T) {
	for _, bad := range []string{
		"localhost", "abc", "1.2.3.4:80", "127.0.0.1 x", "0.0.0.0/0",
		"fe80::1%en0", "256.0.0.1", "[::1]", "127.0.0.1,0.0.0.0",
	} {
		t.Run(bad, func(t *testing.T) {
			cfg, err := loadListen(t, bad, "")
			if err == nil {
				t.Fatalf("LISTEN_HOST=%q принят: %+v", bad, cfg)
			}
			if !strings.Contains(err.Error(), "LISTEN_HOST") {
				t.Errorf("в тексте ошибки нет имени переменной: %v", err)
			}
			if cfg != (Config{}) {
				t.Errorf("при ошибке должна вернуться нулевая конфигурация: %+v", cfg)
			}
		})
	}
}

// Конфигурация, собранная руками (не через Load), не должна открывать все интерфейсы:
// пустой адрес читается как loopback, нераспознанный считается «шире loopback».
func TestListenFailsClosedOnHandBuiltConfig(t *testing.T) {
	if got := (Config{Port: "8080"}).Addr(); got != "127.0.0.1:8080" {
		t.Errorf("пустой ListenHost: Addr() = %q, ожидалось 127.0.0.1:8080", got)
	}
	if (Config{Port: "8080"}).ListensBeyondLoopback() {
		t.Error("пустой ListenHost прочитан как «шире loopback»")
	}
	if !(Config{ListenHost: "не адрес", Port: "8080"}).ListensBeyondLoopback() {
		t.Error("нераспознанный адрес должен считаться «шире loopback»")
	}
}

// Реальное прослушивание по адресу из конфигурации: loopback, не «все интерфейсы».
func TestListenBindsLoopbackByDefault(t *testing.T) {
	cfg, err := loadListen(t, "", "0")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	l, err := net.Listen("tcp", cfg.Addr())
	if err != nil {
		t.Fatalf("Listen(%q): %v", cfg.Addr(), err)
	}
	defer l.Close()
	ip := l.Addr().(*net.TCPAddr).IP
	if !ip.IsLoopback() || ip.IsUnspecified() {
		t.Errorf("сервер слушает %v, ожидался loopback", ip)
	}
}

// main.go открывает порт и собирает сервер по cfg.Addr(), а не по «:порт» (все интерфейсы): сам main тестом не запустить,
// поэтому проверяется исходник.
func TestMainRunsOnConfiguredAddress(t *testing.T) {
	src, err := os.ReadFile("../../main.go")
	if err != nil {
		t.Fatalf("чтение main.go: %v", err)
	}
	text := string(src)
	for _, want := range []string{`net.Listen("tcp", cfg.Addr())`, "server.New(r, cfg.Addr())"} {
		if !strings.Contains(text, want) {
			t.Errorf("main.go должен содержать %s", want)
		}
	}
	if strings.Contains(text, `":" +`) || strings.Contains(text, "cfg.Port") || strings.Contains(text, "r.Run(") {
		t.Error("main.go собирает адрес сам из порта или запускает сервер через r.Run: так сервер слушает все интерфейсы")
	}
}
