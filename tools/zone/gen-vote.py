"""F11: build the 5 AW maps' `_vote` preview materials into mwx_ui.

MWR/MW3 maps have `preview_<map>_vote` (image) + `loadscreen_<map>_vote` (material) in
hmw_nightshade; the AW maps have none, which is the vote-screen checkerboard. This copies each AW
loadscreen image + material under the `_vote` names into the mwx_ui source, and writes the row list
that repack picks up (`zone_source\\mwx_ui\\vote.txt`, one `type,name` per line).

    python tools\\zone\\gen-vote.py            # dry run
    python tools\\zone\\gen-vote.py --write    # copies + writes vote.txt
"""
import argparse
import io
import json
import os
import shutil

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
SRC = os.path.join(GAME, "zonetool", "mwx_ui")
PART = os.path.join(GAME, "zone_source", "mwx_ui", "vote.txt")
MAPS = {
    "mp_greenband": "loadscreen_mp_greenband",
    "mp_spark": "s1_loadscreen_mp_spark",
    "mp_terrace": "s1_loadscreen_mp_terrace",
    "mp_torqued": "s1_loadscreen_mp_torqued_dlc",
    "mp_urban": "s1_loadscreen_mp_urban",
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    rows = []
    for map_name, loadscreen in MAPS.items():
        image_src = os.path.join(SRC, "images", loadscreen + ".h1Image")
        mat_src = os.path.join(SRC, "materials", loadscreen + ".json")
        if not (os.path.exists(image_src) and os.path.exists(mat_src)):
            print("skip %s: missing %s / %s" % (map_name, image_src, mat_src))
            continue
        image_name = "preview_%s_vote" % map_name
        material_name = "loadscreen_%s_vote" % map_name
        rows.append(("image", image_name))
        rows.append(("material", material_name))
        if not args.write:
            print("%-16s image %-28s material %s" % (map_name, image_name, material_name))
            continue
        # image: copy the header + its streamed payloads under the new name
        shutil.copyfile(image_src, os.path.join(SRC, "images", image_name + ".h1Image"))
        folder = os.path.join(SRC, "images")
        for fn in os.listdir(folder):
            if fn.startswith(loadscreen + "_stream") and fn.endswith(".pixels"):
                shutil.copyfile(os.path.join(folder, fn),
                                os.path.join(folder, image_name + fn[len(loadscreen):]))
        # material: same definition, new name and image reference
        doc = json.load(io.open(mat_src, "r", encoding="utf-8-sig", errors="replace"))
        doc["name"] = material_name
        for entry in doc.get("textureTable") or []:
            if isinstance(entry, dict) and entry.get("image") == loadscreen:
                entry["image"] = image_name
        out = os.path.join(SRC, "materials", material_name + ".json")
        io.open(out, "w", encoding="utf-8", newline="\n").write(json.dumps(doc, indent=1))
        print("wrote", image_name, "+", material_name)

    if args.write and rows:
        os.makedirs(os.path.dirname(PART), exist_ok=True)
        with io.open(PART, "w", encoding="utf-8", newline="\r\n") as f:
            f.write("// F11: AW map vote previews (copies of the loadscreens)\n")
            for asset_type, name in rows:
                f.write("%s,%s\n" % (asset_type, name))
        print("wrote", PART, "with", len(rows), "rows")


if __name__ == "__main__":
    main()
