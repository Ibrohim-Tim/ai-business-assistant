# -*- coding: utf-8 -*-
# Проверка имён мутантов: по каждой группе имя начинается с номера ^[A-Z]+\d+, таких имён столько же, сколько
# мутантов в группе, первые слова уникальны (иначе lib/only_names.py выберет не того или двух сразу).
import glob, io, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
bad = 0
for path in sorted(glob.glob(os.path.join(HERE, '..', 'groups', 'mutate_*.py'))):
    name = os.path.basename(path)[7:-3]
    src = io.open(path, encoding='utf-8').read()
    src, n = re.subn(r'\nmain\(\)\s*$', '\n', src)
    assert n == 1, (name, n)
    env = {'__name__': 'x', '__file__': os.path.abspath(path)}
    sys.argv = ['x']
    exec(compile(src, path, 'exec'), env)
    names = [m[0] if isinstance(m[0], str) and not os.path.isabs(m[0]) else m[1] for m in env['M']]
    firsts = [n_.split()[0] if n_.split() else '' for n_ in names]
    good = [f for f in firsts if re.match(r'^[A-Z]+\d+$', f)]
    dups = sorted({f for f in good if good.count(f) > 1})
    wrong = [n_ for n_, f in zip(names, firsts) if not re.match(r'^[A-Z]+\d+$', f)]
    ok = len(good) == len(names) and not dups
    bad += not ok
    print('%-13s мутантов %3d; с номером %3d; повторяющиеся номера %s; без номера %d %s' % (name, len(names), len(good), dups or 'нет', len(wrong), ('(например: %s)' % wrong[0][:40]) if wrong else ''))
print('итог: все группы пригодны' if not bad else 'итог: групп с проблемами %d' % bad)
sys.exit(1 if bad else 0)
