#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Постоянный отдельный кэш сборки Go для мутационных прогонов, с ограничением размера.

Каждый мутант пересобирает пакеты, и общий кэш сборки Go (`go env GOCACHE`) от мутаций разрастался до десятков ГиБ. Временный кэш
на каждый прогон это лечил, но платил минутой сборки с нуля в каждой группе. Здесь кэш постоянный, свой у мутаций и вне
репозитория, а размер держит ограничение.

    каталог   $MUTATION_GOCACHE_DIR, по умолчанию ~/.cache/ai-assistant/mutation-gocache (права 700; общий кэш сборки не трогается)
    лимит     $MUTATION_GOCACHE_MAX_GB, по умолчанию 5 (ГиБ, можно дробное; сумма размеров файлов)
    подрезка  если размер больше лимита, удаляются самые старые по времени изменения файлы, пока размер не станет не больше
              75% лимита; затем пустые подкаталоги. Go сам обновляет время использования записи, поэтому старые это давно
              не нужные. Запись, исчезнувшая из кэша, для Go просто промах: пакет соберётся заново.
    замок     пока идёт прогон, он держит общий замок `.lock` (flock) на каталоге; подрезка берёт исключительный замок без
              ожидания и при неудаче (кэш сейчас использует другой прогон) пропускается: запись нельзя удалять из-под идущей сборки.

Командная строка (для сценариев запуска):
    python3 gocache.py path     подготовить каталог и напечатать путь (для GOCACHE)
    python3 gocache.py trim     подрезать, если больше лимита; печатает «было → стало» в МиБ
    python3 gocache.py size     напечатать размер в МиБ
Коды выхода: 0 — готово; 2 — каталог не создан или это не каталог, либо лимит записан неверно.
"""
import contextlib
import fcntl
import os
import stat
import sys

DEFAULT_MAX_GB = 5.0
TRIM_TO = 0.75
LOCK_NAME = ".lock"
GIB = 1024 ** 3
MIB = 1024 ** 2


class CacheError(Exception):
    pass


def cache_dir(env=None):
    env = os.environ if env is None else env
    value = env.get("MUTATION_GOCACHE_DIR")
    if value:
        return os.path.abspath(os.path.expanduser(value))
    return os.path.join(os.path.expanduser("~"), ".cache", "ai-assistant", "mutation-gocache")


def max_bytes(env=None):
    env = os.environ if env is None else env
    raw = env.get("MUTATION_GOCACHE_MAX_GB")
    if raw is None or raw == "":
        return int(DEFAULT_MAX_GB * GIB)
    try:
        value = float(raw)
    except ValueError:
        raise CacheError("MUTATION_GOCACHE_MAX_GB: нужно число (ГиБ), получено %r" % raw)
    if not value > 0 or value == float("inf"):
        raise CacheError("MUTATION_GOCACHE_MAX_GB: нужно положительное число (ГиБ), получено %r" % raw)
    return int(value * GIB)


def prepare(path):
    """Создаёт каталог с правами 700 (владелец один); ссылка или файл на этом месте не принимаются."""
    try:
        if os.path.lexists(path):
            st = os.lstat(path)
            if not stat.S_ISDIR(st.st_mode):  # lstat не идёт по ссылке: ссылка на каталог сюда не проходит
                raise CacheError("%s: это не каталог (ссылка или файл), кэш не используется" % path)
            if st.st_uid != os.getuid():
                raise CacheError("%s: каталог принадлежит другому пользователю, кэш не используется" % path)
            if stat.S_IMODE(st.st_mode) != 0o700:
                os.chmod(path, 0o700)
        else:
            os.makedirs(path, mode=0o700)
            os.chmod(path, 0o700)
    except OSError as exc:
        raise CacheError("%s: каталог кэша не создан (%s)" % (path, exc.strerror or exc))
    return path


def _files(path):
    """Все обычные файлы кэша кроме замка: (время изменения, размер, путь)."""
    out = []
    stack = [path]
    while stack:
        current = stack.pop()
        try:
            entries = list(os.scandir(current))
        except OSError:
            continue
        for entry in entries:
            try:
                if entry.is_dir(follow_symlinks=False):
                    stack.append(entry.path)
                elif entry.is_file(follow_symlinks=False):
                    if current == path and entry.name == LOCK_NAME:
                        continue
                    st = entry.stat(follow_symlinks=False)
                    out.append((st.st_mtime, st.st_size, entry.path))
            except OSError:
                continue
    return out


def size(path):
    return sum(s for _, s, _ in _files(path))


def _remove_empty_dirs(path):
    for current, _dirs, _names in os.walk(path, topdown=False):
        if current == path:
            continue
        try:
            os.rmdir(current)
        except OSError:
            pass


def trim_unlocked(path, limit):
    """Подрезка без замка (вызывать только под исключительным замком). Возвращает (было, стало) в байтах."""
    files = _files(path)
    total = sum(s for _, s, _ in files)
    before = total
    if total <= limit:
        return before, total
    target = int(limit * TRIM_TO)
    for _mtime, file_size, file_path in sorted(files):
        if total <= target:
            break
        try:
            os.remove(file_path)
            total -= file_size
        except OSError:
            continue
    _remove_empty_dirs(path)
    return before, total


class Guard:
    """Держит общий замок на каталоге кэша на время прогона и подрезает его, когда это безопасно."""

    def __init__(self, path=None, limit=None):
        self.path = prepare(path or cache_dir())
        self.limit = max_bytes() if limit is None else limit
        try:
            self.fd = os.open(os.path.join(self.path, LOCK_NAME), os.O_RDWR | os.O_CREAT, 0o600)
            fcntl.flock(self.fd, fcntl.LOCK_SH)
        except OSError as exc:
            raise CacheError("%s: замок кэша не взят (%s)" % (self.path, exc.strerror or exc))

    def trim(self):
        """Подрезает кэш, если он больше лимита и больше никто его не использует. Возвращает (было, стало) или None, если
        подрезка пропущена из-за другого прогона."""
        if self.fd is None:
            return None
        before = size(self.path)
        if before <= self.limit:
            return before, before
        try:
            fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            fcntl.flock(self.fd, fcntl.LOCK_SH)
            return None
        try:
            return trim_unlocked(self.path, self.limit)
        finally:
            fcntl.flock(self.fd, fcntl.LOCK_SH)

    def close(self):
        if self.fd is not None:
            try:
                os.close(self.fd)
            finally:
                self.fd = None


@contextlib.contextmanager
def held(path=None, limit=None):
    guard = Guard(path, limit)
    try:
        yield guard
    finally:
        guard.close()


def main(argv):
    if len(argv) != 2 or argv[1] not in ("path", "trim", "size"):
        sys.stderr.write("использование: gocache.py path|trim|size\n")
        return 2
    try:
        if argv[1] == "path":
            path = prepare(cache_dir())
            max_bytes()
            print(path)
        elif argv[1] == "size":
            print("%d" % (size(prepare(cache_dir())) // MIB))
        else:
            with held() as guard:
                result = guard.trim()
            if result is None:
                print("подрезка пропущена: кэш сейчас использует другой прогон")
            else:
                print("кэш мутаций: %d МиБ → %d МиБ (лимит %d МиБ)" % (result[0] // MIB, result[1] // MIB, guard.limit // MIB))
    except CacheError as exc:
        sys.stderr.write("ОШИБКА: %s\n" % exc)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
