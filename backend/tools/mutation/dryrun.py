# -*- coding: utf-8 -*-
# Сухая проверка: у каждого мутанта шаблон «было» встречается в файле нужное число раз.
# Ничего не запускает и не меняет. Использование: python3 dryrun.py [группа ...]
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
wanted = set(sys.argv[1:])
paths = sorted(glob.glob(os.path.join(HERE, 'groups', 'mutate_*.py')))
for path in paths:
    name = os.path.basename(path)[:-3]
    if wanted and name[len('mutate_'):] not in wanted:
        continue
    src = open(path, encoding='utf-8').read()
    src, replaced = re.subn(r'\nmain\(\)\s*$', '\n', src)
    if replaced != 1:  # без этого группа выполнила бы все мутации при загрузке
        print('в группе %s хвостовой вызов main() найден %d раз вместо одного' % (name, replaced), file=sys.stderr)
        sys.exit(2)
    g = {'__name__': 'x', '__file__': path}
    sys.argv = [name]
    exec(compile(src, name, 'exec'), g)
    M = g['M']; cache = {}; bad = []
    for m in M:
        if isinstance(m[0], str) and not os.path.isabs(m[0]):   # (имя, old, new) для text.go
            f, nm, pairs = g['TEXT'], m[0], [(m[1], m[2])]
        else:
            f, nm, pairs = m[0], m[1], m[2]
        t = cache.setdefault(f, open(f, encoding='utf-8').read())
        for p in pairs:
            want = p[2] if len(p) > 2 else 1
            if t.count(p[0]) != want:
                bad.append((nm, t.count(p[0]), want)); break
    print('%-22s мутантов %3d; шаблон не найден нужное число раз: %s' % (name, len(M), bad if bad else 'нет'))
