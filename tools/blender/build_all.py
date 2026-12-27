"""Rebuild the whole art kit.

  blender --background --factory-startup --python-exit-code 1 \
          --python tools/blender/build_all.py -- [--only id,id] [--no-render] [--no-beauty] [--res 800] \
          [--install]
  python tools/blender/build_all.py --check

Everything is regenerated deterministically from an empty scene. Output:
  out/models/<id>.glb, out/previews/*.png, out/manifest.json

The game does not load out/ (git ignores it): it loads the copies in assets/models, and those are
what gets committed. --install makes that copy, and only when the run ends with no contract
violation. It copies every model of the contract and manifest.json, also with --only: each run
verifies all of them and rewrites the manifest for all of them, so the installed manifest always
describes the installed models. It never deletes anything from assets/models (dev_probe.glb there
comes from tools/dev/make_probe.py).

--check builds and copies nothing and needs no Blender: it compares every model of the contract and
manifest.json in out/ with assets/models byte for byte, lists the ones that differ or are missing,
and exits 1 if there are any. Run it before committing a change to a model.
"""
import filecmp
import json
import os
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

OUT = os.path.join(HERE, "out")
MODELS = os.path.join(OUT, "models")
PREVIEWS = os.path.join(OUT, "previews")
INSTALL_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "assets", "models")   # what the game loads


def differing_files(src_dir, dst_dir, names):
    """Compare the files called names in src_dir with their copies in dst_dir, byte for byte.

    Returns [(name, what is wrong)] for the ones that are not identical; empty when all match.
    """
    bad = []
    for n in names:
        src, dst = os.path.join(src_dir, n), os.path.join(dst_dir, n)
        if not os.path.isfile(src):
            bad.append((n, "not built: no such file in %s" % src_dir))
        elif not os.path.isfile(dst):
            bad.append((n, "missing from %s" % dst_dir))
        elif not filecmp.cmp(src, dst, shallow=False):
            bad.append((n, "differs"))
    return bad


def install_files(src_dir, dst_dir, names):
    """Make the files called names in dst_dir identical to those in src_dir.

    Every other file in dst_dir is left alone, and so is a copy that is already identical.
    Returns the names that had to be written.
    """
    os.makedirs(dst_dir, exist_ok=True)
    written = [n for n, _ in differing_files(src_dir, dst_dir, names)]
    for n in written:
        shutil.copyfile(os.path.join(src_dir, n), os.path.join(dst_dir, n))
    return written


def check():
    """The --check run: 0 when assets/models holds exactly what out/ holds for the whole kit."""
    from kit import contract   # plain data: importing it does not need Blender
    if not os.path.isdir(MODELS):
        print("check: %s does not exist, so there is nothing to compare: build first "
              "(see the top of tools/blender/build_all.py)" % MODELS)
        return 1
    glbs = [i + ".glb" for i in contract.SPECS]
    bad = differing_files(MODELS, INSTALL_DIR, glbs) + differing_files(OUT, INSTALL_DIR, ["manifest.json"])
    for n, why in bad:
        print("  %-30s %s" % (n, why))
    if bad:
        print("check: %d of %d files in %s do not match %s (build with --install to rebuild, verify "
              "and copy them)" % (len(bad), len(glbs) + 1, INSTALL_DIR, OUT))
        return 1
    print("check: all %d files in %s match %s" % (len(glbs) + 1, INSTALL_DIR, OUT))
    return 0


# --check runs before Blender is needed, so plain Python can run it (it has no `--` either).
if "--check" in sys.argv[1:]:
    if "--install" in sys.argv[1:]:
        raise SystemExit("--check builds and copies nothing: use it without --install")
    raise SystemExit(check())

import bpy  # noqa: E402

from kit import common, blocks, people, slingshot, rocks, env, contract, verify, preview  # noqa: E402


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
    do_install = "--install" in argv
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
    if do_install:
        written = (install_files(MODELS, INSTALL_DIR, [i + ".glb" for i in ids])
                   + install_files(OUT, INSTALL_DIR, ["manifest.json"]))
        print("installed %d files in %s (%d changed)" % (len(ids) + 1, INSTALL_DIR, len(written)))


main()
