"""Cross-check: the compass image each map script asks for exists in that map's H1 dump."""
import io
import os
import re

root = r'F:\hmw-workspace\work\waw\pipeline'
problems = []
maps = sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root, d)))
for m in maps:
    script = os.path.join(root, m, 'scripts', 'mp', '%s.gsc' % m)
    csv = os.path.join(root, m, 'dump', m, '%s.csv' % m)
    if not os.path.isfile(script) or not os.path.isfile(csv):
        problems.append((m, 'missing file'))
        continue
    text = io.open(script, encoding='utf-8', errors='replace').read()
    match = re.search(r'setupminimap\(\s*"([^"]+)"', text)
    if not match:
        problems.append((m, 'no setupminimap'))
        continue
    name = match.group(1)
    names = set()
    for line in io.open(csv, encoding='utf-8', errors='replace'):
        parts = line.rstrip().split(',')
        if len(parts) >= 2:
            names.add(parts[-1].lstrip(','))
    if name not in names:
        problems.append((m, 'compass %s not in dump' % name))
print('maps checked %d, problems %d' % (len(maps), len(problems)))
for entry in problems[:10]:
    print(' ', entry)
