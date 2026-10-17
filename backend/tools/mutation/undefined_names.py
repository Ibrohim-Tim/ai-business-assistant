# -*- coding: utf-8 -*-
# Поиск неопределённых имён через symtable (области видимости считает сам интерпретатор):
# аргументы, переменные циклов и comprehension, except-as, with-as, импорты, global, вложенные функции.
import builtins, symtable, sys


def walk(table):
    yield table
    for child in table.get_children():
        yield from walk(child)


def undefined(path):
    src = open(path, encoding='utf-8').read()
    top = symtable.symtable(src, path, 'exec')
    defined = set()
    for s in top.get_symbols():
        if s.is_assigned() or s.is_imported() or s.is_namespace():
            defined.add(s.get_name())
    for t in walk(top):  # global X внутри функции с присваиванием определяет X на уровне модуля
        for s in t.get_symbols():
            if s.is_declared_global() and s.is_assigned():
                defined.add(s.get_name())
    known = set(dir(builtins)) | {'__file__', '__name__', '__doc__'}
    bad = {}
    for t in walk(top):
        for s in t.get_symbols():
            n = s.get_name()
            if not s.is_referenced() or n in known:
                continue
            if t is top:
                if n not in defined:
                    bad.setdefault(n, []).append(t.get_name())
            elif s.is_global() and n not in defined:
                bad.setdefault(n, []).append(t.get_name())
    return bad


if __name__ == '__main__':
    for path in sys.argv[1:]:
        bad = undefined(path)
        print('%s: неопределённых имён %d %s' % (path.split('/')[-1], len(bad), ''.join('\n    %s (в области: %s)' % (n, ', '.join(sorted(set(w)))) for n, w in sorted(bad.items()))))
