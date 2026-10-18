# -*- coding: utf-8 -*-
# Запускает группу groups/mutate_<группа>.py только на мутантах с перечисленными номерами. Номер это
# первое слово имени мутанта (K39, H7, T1); сравнение точное, не по префиксу.
#   python3 lib/only_names.py <группа> <номер> [<номер> ...]
# Если какого-то номера в группе нет, печатается ошибка и выход с кодом 2 ДО базового прогона и до
# изменения файлов. Мутанты, применение и откат берутся из группы без изменений.
import io, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))


def mutant_name(m):
    # (имя, было, стало) у over30, tplonly, runwayforbid; (файл, имя, пары[, тесты]) у остальных
    if isinstance(m[0], str) and not os.path.isabs(m[0]):
        return m[0]
    return m[1]


def main():
    if len(sys.argv) < 3:
        print('использование: only_names.py <группа> <номер> [<номер> ...]', file=sys.stderr)
        sys.exit(2)
    group, ids = sys.argv[1], sys.argv[2:]
    path = os.path.join(HERE, '..', 'groups', 'mutate_%s.py' % group)
    if not os.path.exists(path):
        print('нет группы %s (%s)' % (group, path), file=sys.stderr)
        sys.exit(2)
    src = io.open(path, encoding='utf-8').read()
    # Хвостовой вызов main() группы убираем (его вызовем сами после отбора). Если он не найден ровно один раз,
    # группа выполнила бы все мутации при загрузке, поэтому это ошибка до любых действий.
    src, replaced = re.subn(r'\nmain\(\)\s*$', '\n', src)
    if replaced != 1:
        print('в группе %s хвостовой вызов main() найден %d раз вместо одного (мутанты и файлы не тронуты)' % (group, replaced), file=sys.stderr)
        sys.exit(2)
    sys.argv = [sys.argv[0]]
    env = {'__name__': '__main__', '__file__': os.path.abspath(path)}
    exec(compile(src, path, 'exec'), env)
    M = env['M']
    first = [mutant_name(m).split()[0] if mutant_name(m).split() else '' for m in M]
    missing = [i for i in ids if i not in first]
    if missing:
        print('в группе %s нет мутантов с номерами: %s (мутанты и файлы не тронуты)' % (group, ', '.join(missing)), file=sys.stderr)
        sys.exit(2)
    wanted = set(ids)
    M[:] = [m for m, f in zip(M, first) if f in wanted]
    print('группа %s: выбрано мутантов %d из %d (%s)' % (group, len(M), len(first), ' '.join(ids)), flush=True)
    env['main']()


main()
