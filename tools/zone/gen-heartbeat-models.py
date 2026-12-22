"""SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the heartbeat sensor on h1_febsmg (MAC-10) and h1_saw
(M249) mounts on the gun's foregrip rail, so their models need a `tag_heartbeat` at the position
of `tag_foregrip_rail`. A same-name asset never wins over the streamed stock model
(docs/subsystems/zones.md), so the tag goes onto the resident `mwx_` copies of the two gun models
(part `mwr_w1w3_models` of mwx_weapons, repack.ps1) - the same way Q20 2b tagged the W1-W3 models.

This script only copies + renames: it writes `q20_mwx\\xmodel\\mwx_<model>.xmb` with the internal
name replaced. The tag itself is added by hmw-workbench (`add_tag tag_heartbeat copy_from
tag_foregrip_rail`, then `save_model`), which writes `<model>.xmb.bak` + `<model>.tags.json` next
to it; the MCP calls are recorded in reports\\SIDE-ATTACH-FIX-2.md. Run
tools\\zone\\mwx-part-manifest.ps1 afterwards (it rebuilds q20_mwx.csv with the surface rows).

Re-running is safe: a model that already has a .tags.json (tagged by the workbench) is left alone,
so a rebuild never drops the tag.

usage: python -I gen-heartbeat-models.py [--dump DIR] [--dst DIR]
"""
import argparse, os, shutil

ap = argparse.ArgumentParser()
ap.add_argument("--dump", default=r"F:\hmw-workspace\work\dump")
ap.add_argument("--dst", default=r"F:\hmw-workspace\work\dump\q20_mwx")
a = ap.parse_args()

# (source dump, model) - the view and the world model of each gun, from its def
# (hmw-workbench -info h1_febsmg_mp / h1_saw_mp).
models = [
    ("hmw_mwr_weapons", "wpn_h1_smg_mac10_patch_vm_camo"),
    ("hmw_mwr_weapons", "wpn_h1_smg_mac10_patch_npc_camo"),
    ("mwr_stock_models", "wpn_h1_lmg_m249_vm_camo"),
    ("mwr_stock_models", "wpn_h1_lmg_m249_npc_camo"),
]

out_dir = os.path.join(a.dst, "xmodel")
os.makedirs(out_dir, exist_ok=True)

for dump, model in models:
    src = os.path.join(a.dump, dump, "xmodel", model + ".xmb")
    dst = os.path.join(out_dir, "mwx_" + model + ".xmb")
    if not os.path.exists(src):
        raise SystemExit("missing " + src)
    if os.path.exists(dst + ".tags.json"):
        print("mwx_%s: already tagged, left alone" % model)
        continue
    data = open(src, "rb").read()
    needle = model.encode() + b"\0"
    # Only the header name (offset 688, the same offset q20-gather-models.ps1 asserts) is renamed:
    # a second occurrence is the model's part name, which the existing mwx_ copies keep (e.g.
    # mwx_wpn_h1_lmg_rpd_vm_camo still carries `wpn_h1_lmg_rpd_vm_camo` as its part).
    if data.find(needle) != 688:
        raise SystemExit("%s: header name not at offset 688" % model)
    open(dst, "wb").write(data[:688] + ("mwx_" + model).encode() + data[688 + len(needle) - 1:])
    print("mwx_%s <- %s" % (model, dump))
