# -*- coding: utf-8 -*-
# Запускает группу groups/mutate_<group>.py только на мутантах, чей файл оканчивается на заданный путь
# (по умолчанию handlers/assistant.go). Мутанты, применение и откат берутся из группы без изменений.
#   python3 lib/only_file.py <группа> [суффикс_пути]
import io, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
group = sys.argv[1]
suffix = sys.argv[2] if len(sys.argv) > 2 else 'handlers/assistant.go'
path = os.path.join(HERE, '..', 'groups', 'mutate_%s.py' % group)
src = io.open(path, encoding='utf-8').read()
src = re.sub(r'\nmain\(\)\s*$', '\n', src)
sys.argv = [sys.argv[0]]
env = {'__name__': '__main__', '__file__': os.path.abspath(path)}
exec(compile(src, path, 'exec'), env)
M = env['M']
before = len(M)
M[:] = [m for m in M if str(m[0]).endswith(suffix)]
print('группа %s: мутантов в группе %d, на %s %d' % (group, before, suffix, len(M)), flush=True)
env['main']()
