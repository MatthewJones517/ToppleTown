"""Rebuild the whole art kit.

  blender --background --factory-startup --python-exit-code 1 \
          --python tools/blender/build_all.py -- [--only id,id] [--no-render] [--no-beauty] [--res 800]

Everything is regenerated deterministically from an empty scene. Output:
  out/models/<id>.glb, out/previews/*.png, out/manifest.json
"""
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import bpy  # noqa: E402

from kit import common, blocks, people, slingshot, rocks, env, contract, verify, preview  # noqa: E402

OUT = os.path.join(HERE, "out")
MODELS = os.path.join(OUT, "models")
PREVIEWS = os.path.join(OUT, "previews")


def registry():
    reg = {}
    for asset_id in contract.SPECS:
        if asset_id.startswith("block_"):
            fn = getattr(blocks, asset_id[len("block_"):])
        elif asset_id.startswith("villager_"):
            fn = getattr(people, asset_id)
        elif asset_id in ("slingshot", "pouch"):
            fn = getattr(slingshot, asset_id)
        elif asset_id.startswith("rock_"):
            fn = getattr(rocks, asset_id)
        else:
            fn = getattr(env, asset_id)
        reg[asset_id] = fn
    return reg


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = None
    do_render = "--no-render" not in argv
    do_beauty = "--no-beauty" not in argv
    res = 800
    if "--only" in argv:
        only = [s for s in argv[argv.index("--only") + 1].split(",") if s]
    if "--res" in argv:
        res = int(argv[argv.index("--res") + 1])
    os.makedirs(MODELS, exist_ok=True)
    os.makedirs(PREVIEWS, exist_ok=True)
    reg = registry()
    ids = list(contract.SPECS)
    build_ids = only if only else ids
    for i in build_ids:
        if i not in reg:
            raise SystemExit("unknown asset id %r" % i)
    old = {}
    mpath = os.path.join(OUT, "manifest.json")
    if os.path.exists(mpath):
        try:
            with open(mpath, "r", encoding="utf-8") as fh:
                old = json.load(fh).get("assets", {})
        except Exception:
            old = {}
    t0 = time.time()
    extra = {}
    # ---- build + export
    for asset_id in build_ids:
        common.reset_scene()
        a = reg[asset_id]()
        assert a.id == asset_id, (a.id, asset_id)
        common.finalize(a)
        common.export_glb(os.path.join(MODELS, asset_id + ".glb"))
        extra[asset_id] = {"meta": a.meta, "notes": a.notes}
        print("built %-26s %.1fs" % (asset_id, time.time() - t0))
    # ---- verify (all) + previews (built ones)
    assets = {}
    failures = {}
    for asset_id in ids:
        path = os.path.join(MODELS, asset_id + ".glb")
        if not os.path.exists(path):
            failures[asset_id] = ["GLB missing"]
            continue
        entry, errors, warnings, (root, objs) = verify.verify(asset_id, path)
        entry["bytes"] = os.path.getsize(path)
        ex = extra.get(asset_id) or {"meta": old.get(asset_id, {}).get("meta", {}),
                                    "notes": old.get(asset_id, {}).get("notes", [])}
        entry["meta"] = ex["meta"]
        entry["notes"] = ex["notes"]
        assets[asset_id] = entry
        if errors:
            failures[asset_id] = errors
        if do_render and asset_id in build_ids:
            preview.render_asset(asset_id, root, objs, PREVIEWS, res)
        print("verified %-26s tris=%-5d %s" % (asset_id, entry["triangles"], "OK" if not errors else "FAIL"))
    manifest = {
        "generator": "tools/blender/build_all.py",
        "axes": "glTF: +Y up, right handed, front of characters toward +Z, units metres",
        "vertex_color": "COLOR_0 = baked ambient occlusion tint, multiply over base colour",
        "palette": {k: {"hex": v[0], "linear": [round(c, 5) for c in common.hex_to_linear(v[0])],
                        "roughness": v[1], "metallic": v[2]} for k, v in common.PALETTE.items()},
        "assets": assets,
        "failures": failures,
    }
    with open(mpath, "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, indent=1)
    if do_render:
        preview.contact_sheets(PREVIEWS, ids)
        if do_beauty and not failures:
            preview.beauty_structure(MODELS, os.path.join(PREVIEWS, "beauty_structure.png"), assets)
            preview.beauty_lineup(MODELS, os.path.join(PREVIEWS, "beauty_lineup.png"))
            preview.vertex_color_sheet(MODELS, os.path.join(PREVIEWS, "sheet_vertex_colors.png"))
    print("total %.1fs" % (time.time() - t0))
    if failures:
        print("\n==================== CONTRACT VIOLATIONS ====================")
        for k, errs in failures.items():
            for e in errs:
                print("  %-26s %s" % (k, e))
        raise SystemExit(1)
    print("ALL %d ASSETS PASS THE CONTRACT" % len(assets))


main()
