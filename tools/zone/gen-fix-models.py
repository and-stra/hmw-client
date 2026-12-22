"""SIDE-ATTACH-FIX-2 (22 Dec): the mwx_ copies of the gun models whose attachment mount needs a tag
fit, and the reasons. A same-name asset never wins over the streamed stock model
(docs/subsystems/zones.md), so a tag fix goes onto a resident `mwx_` copy (part `mwr_w1w3_models` of
mwx_weapons, repack.ps1); weapon.cpp use_mwx_models points the def at the copy at level setup.

This script only copies + renames: it writes `q20_mwx\\xmodel\\mwx_<model>.xmb` with the header name
replaced. The tags are added/moved by tools\\zone\\fit-attach-tags.ps1 (hmw-workbench MCP: add_tag /
move_tag / save_model, the same pattern as hmw-workbench\\tools\\fit-crossbow-tags.ps1); run
tools\\zone\\mwx-part-manifest.ps1 afterwards to rebuild q20_mwx.csv with the surface rows.

Why each model:
  - h1_febsmg (MAC-10) and h1_saw (M249): the heartbeat sensor mounts on the foregrip rail, so the
    copy gets tag_heartbeat (copied from tag_foregrip_rail).
  - h2_mp5 and h2_pm9: their tag_thermal_scope sits above the rail, so the thermal scope floats; the
    copy's tag is moved down onto the rail.
  - h2_aac: the acog needs tag_acog, which only the world model had; the copy of the view model gets
    it (copied from tag_acog_2).

Re-running is safe: a model that already has a .tags.json (tagged by the workbench) is left alone,
so a rebuild never drops a tag.

usage: python -I gen-fix-models.py [--dump DIR] [--dst DIR]
"""
import argparse, os

ap = argparse.ArgumentParser()
ap.add_argument("--dump", default=r"F:\hmw-workspace\work\dump")
ap.add_argument("--dst", default=r"F:\hmw-workspace\work\dump\q20_mwx")
a = ap.parse_args()

# (source dump, model, why)
models = [
    ("hmw_mwr_weapons", "wpn_h1_smg_mac10_patch_vm_camo", "h1_febsmg heartbeat on the foregrip rail"),
    ("hmw_mwr_weapons", "wpn_h1_smg_mac10_patch_npc_camo", "h1_febsmg heartbeat on the foregrip rail"),
    ("mwr_stock_models", "wpn_h1_lmg_m249_vm_camo", "h1_saw heartbeat on the foregrip rail"),
    ("mwr_stock_models", "wpn_h1_lmg_m249_npc_camo", "h1_saw heartbeat on the foregrip rail"),
    ("hmw_nightshade", "vm_h2_mp5", "h2_mp5 thermal scope down onto the rail"),
    ("hmw_nightshade", "npc_h2_mp5", "h2_mp5 thermal scope down onto the rail"),
    ("hmw_nightshade", "wpn_iw5_pp90_vm", "h2_pm9 thermal scope down onto the rail"),
    ("hmw_nightshade", "wpn_iw5_pp90_npc", "h2_pm9 thermal scope down onto the rail"),
    ("hmw_nightshade", "wpn_iw6_aac_vm", "h2_aac acog needs tag_acog on the view model"),
]

out_dir = os.path.join(a.dst, "xmodel")
os.makedirs(out_dir, exist_ok=True)

for dump, model, why in models:
    src = os.path.join(a.dump, dump, "xmodel", model + ".xmb")
    dst = os.path.join(out_dir, "mwx_" + model + ".xmb")
    if not os.path.exists(src):
        raise SystemExit("missing " + src)
    if os.path.exists(dst + ".tags.json") or os.path.exists(os.path.join(out_dir, "mwx_" + model + ".tags.json")):
        print("mwx_%s: already tagged, left alone (%s)" % (model, why))
        continue
    data = open(src, "rb").read()
    needle = model.encode() + b"\0"
    # Only the header name (offset 688, the same offset q20-gather-models.ps1 asserts) is renamed:
    # a second occurrence is the model's part name, which the existing mwx_ copies keep (e.g.
    # mwx_wpn_h1_lmg_rpd_vm_camo still carries `wpn_h1_lmg_rpd_vm_camo` as its part).
    if data.find(needle) != 688:
        raise SystemExit("%s: header name not at offset 688" % model)
    open(dst, "wb").write(data[:688] + ("mwx_" + model).encode() + data[688 + len(needle) - 1:])
    print("mwx_%s <- %s  (%s)" % (model, dump, why))
