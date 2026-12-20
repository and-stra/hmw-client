"""G10 (15 Dec): resident mwx_ copies of attachment models that otherwise stream only with a gun's
transient zone. weapon.cpp use_mwx_models points every attachment at its mwx_ copy; without the copy
the stock model (the S-Tac scope) draws a grey full-screen slab next to the resident mwx_ gun.

Copies <dump>\\xmodel\\<name>.xmb to <dst>\\xmodel\\mwx_<name>.xmb, renames its surfaces to mwx_<surf>
(xmodel + xsurface name strings), and appends the rows to <dst>\\q20_mwx.csv (part mwr_w1w3_models in
repack.ps1). Run, then repack mwx_weapons; the asset-list diff must show only the new mwx_ rows.
usage: python -I mwx-attach-copies.py [--src DIR] [--dst DIR] model ...

Runs so far (15 Dec, X16/G10 - the only 5 attachment models mwx_weapons did not carry, all scopes that
stream with the stock gun's transient zone):
  python -I mwx-attach-copies.py                       (S-Tac scope, default list, mwr_stock_models)
  python -I mwx-attach-copies.py --src "F:\games\Call of Duty Modern Warfare Remastered\dump\weapon_models"
      attach_h1_scope_dragunov_vm_patch_mp attach_h1_scope_dragunov_vm_patch_wet_mp
      attach_h1_scope_dragunov_npc_mp attach_h1_scope_dragunov_npc_wet_mp
      (x64zt dumpzone mp_vm_dragunov_base_p_tr / mp_wm_dragunov_base_tr)
The R700 scope needs none: the R700 gun is not swapped, so gun and scope stream together.
"""
import argparse, os, re

ap = argparse.ArgumentParser()
ap.add_argument("--src", default=r"F:\hmw-workspace\work\dump\mwr_stock_models")
ap.add_argument("--dst", default=r"F:\hmw-workspace\work\dump\q20_mwx")
ap.add_argument("models", nargs="*", default=[
    "attach_h1_scope_tac330_vm_camo", "attach_h1_scope_tac330_vm_wet_camo",
    "attach_h1_scope_tac330_npc_camo", "attach_h1_scope_tac330_npc_wet_camo"])
a = ap.parse_args()


def rename(data, old, new):
    o = old.encode() + b"\0"
    if data.count(o) != 1:
        raise SystemExit(f"{old}: found {data.count(o)} times")
    return data.replace(o, new.encode() + b"\0")


rows, surfaces = [], set()
for m in a.models:
    d = open(os.path.join(a.src, "xmodel", m + ".xmb"), "rb").read()
    d = rename(d, m, "mwx_" + m)
    surfs = [x.decode() for x in re.findall(rb"([0-9a-f]{8}_[0-9a-f]{8}_\d{3})\0", d)]
    for s in surfs:
        d = rename(d, s, "mwx_" + s)
    surfaces.update(surfs)
    open(os.path.join(a.dst, "xmodel", "mwx_" + m + ".xmb"), "wb").write(d)
    rows += ["xmodel,mwx_" + m] + ["xmodelsurfs,mwx_" + s for s in surfs]
    print(f"mwx_{m}: {len(surfs)} surfaces")

for s in sorted(surfaces):
    d = open(os.path.join(a.src, "xsurface", s + ".xsb"), "rb").read()
    open(os.path.join(a.dst, "xsurface", "mwx_" + s + ".xsb"), "wb").write(rename(d, s, "mwx_" + s))

csv = os.path.join(a.dst, "q20_mwx.csv")
text = open(csv, "rb").read().decode()
nl = "\r\n" if "\r\n" in text else "\n"
have = set(text.split(nl))
add = [r for r in dict.fromkeys(rows) if r not in have]
if add:
    if not text.endswith(nl):
        text += nl
    open(csv, "wb").write((text + nl.join(add) + nl).encode())
print(f"csv: +{len(add)} rows")
