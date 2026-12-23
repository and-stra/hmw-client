"""Surfaces lit by an omni primary light (type 3) fall back to their lightmap (23 Dec 2026, workaround).

On the WaW ports such a surface is drawn black (subway: floor and pillars under six lamps; bgate, docks
and drum have one each), although lights and techsets look like those of the MW3 ports that work. Spot
lights (type 2) are fine. An empty light environment makes the game use the baked light alone, which
WaW's lightmap has. To do: the real cause, then drop this step.

    python omni-to-lightmap.py --commap <dump\\maps\\mp\\mp_waw_x.d3dbsp.commap.json> [--write]
"""
import argparse
import json

ap = argparse.ArgumentParser()
ap.add_argument('--commap', required=True)
ap.add_argument('--write', action='store_true')
args = ap.parse_args()
with open(args.commap, encoding='utf-8') as handle:
    data = json.load(handle)
omni = {light['primaryLightIndex'] for light in data['primaryLight'] if light['type'] == 3}
count = 0
for env in data['primaryLightEnv']:
    if env['numIndices'] and any(i in omni for i in env['primaryLightIndices'][:env['numIndices']]):
        env['primaryLightIndices'], env['numIndices'] = [0, 0, 0, 0], 0
        count += 1
print('%d omni light(s), %d environment(s) emptied' % (len(omni), count))
if args.write and count:
    with open(args.commap, 'w', encoding='utf-8', newline='\n') as handle:
        json.dump(data, handle, indent=4)
