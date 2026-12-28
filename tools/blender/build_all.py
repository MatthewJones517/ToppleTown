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
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)     # so that "from kit import ..." works whatever the current directory is

OUT_DIR = os.path.join(HERE, "out")
MODELS_DIR = os.path.join(OUT_DIR, "models")
PREVIEWS_DIR = os.path.join(OUT_DIR, "previews")
MANIFEST_NAME = "manifest.json"
MANIFEST_PATH = os.path.join(OUT_DIR, MANIFEST_NAME)
INSTALL_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "assets", "models")   # what the game loads


def differing_files(source_dir, target_dir, names):
    """Compare the files called names in source_dir with their copies in target_dir, byte for byte.

    Returns [(name, what is wrong)] for the ones that are not identical; empty when all match.
    """
    mismatches = []
    for name in names:
        source, target = os.path.join(source_dir, name), os.path.join(target_dir, name)
        if not os.path.isfile(source):
            mismatches.append((name, "not built: no such file in %s" % source_dir))
        elif not os.path.isfile(target):
            mismatches.append((name, "missing from %s" % target_dir))
        elif not filecmp.cmp(source, target, shallow=False):
            mismatches.append((name, "differs"))
    return mismatches


def install_files(source_dir, target_dir, names):
    """Make the files called names in target_dir identical to those in source_dir.

    Every other file in target_dir is left alone, and so is a copy that is already identical.
    Returns the names that had to be written.
    """
    os.makedirs(target_dir, exist_ok=True)
    names_to_write = [name for name, _ in differing_files(source_dir, target_dir, names)]
    for name in names_to_write:
        shutil.copyfile(os.path.join(source_dir, name), os.path.join(target_dir, name))
    return names_to_write


def check():
    """The --check run: 0 when assets/models holds exactly what out/ holds for the whole kit."""
    from kit import contract   # plain data: importing it does not need Blender
    if not os.path.isdir(MODELS_DIR):
        print("check: %s does not exist, so there is nothing to compare: build first "
              "(see the top of tools/blender/build_all.py)" % MODELS_DIR)
        return 1
    glb_names = [asset_id + ".glb" for asset_id in contract.SPECS]
    mismatches = (differing_files(MODELS_DIR, INSTALL_DIR, glb_names)
                  + differing_files(OUT_DIR, INSTALL_DIR, [MANIFEST_NAME]))
    file_count = len(glb_names) + 1     # every model, and the manifest
    for name, problem in mismatches:
        print("  %-30s %s" % (name, problem))
    if mismatches:
        print("check: %d of %d files in %s do not match %s (build with --install to rebuild, verify "
              "and copy them)" % (len(mismatches), file_count, INSTALL_DIR, OUT_DIR))
        return 1
    print("check: all %d files in %s match %s" % (file_count, INSTALL_DIR, OUT_DIR))
    return 0


# --check runs before Blender is needed, so plain Python can run it (it has no `--` either).
if "--check" in sys.argv[1:]:
    if "--install" in sys.argv[1:]:
        raise SystemExit("--check builds and copies nothing: use it without --install")
    raise SystemExit(check())

import bpy  # noqa: E402

from kit import common, blocks, people, slingshot, rocks, env, contract, verify, preview  # noqa: E402


def generators_by_id():
    """asset id -> the function that builds that asset, looked up by name in the module of its family."""
    generators = {}
    for asset_id in contract.SPECS:
        if asset_id.startswith("block_"):
            generator = getattr(blocks, asset_id[len("block_"):])
        elif asset_id.startswith("villager_"):
            generator = getattr(people, asset_id)
        elif asset_id in ("slingshot", "pouch"):
            generator = getattr(slingshot, asset_id)
        elif asset_id.startswith("rock_"):
            generator = getattr(rocks, asset_id)
        else:
            generator = getattr(env, asset_id)
        generators[asset_id] = generator
    return generators


def parse_options():
    """The options that follow `--` on the Blender command line (see the top of this file)."""
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    options = SimpleNamespace(
        only_ids=None,                              # None = build everything
        should_render_previews="--no-render" not in argv,
        should_render_beauty_shots="--no-beauty" not in argv,
        should_install="--install" in argv,
        preview_resolution=800,
    )
    if "--only" in argv:
        options.only_ids = [asset_id for asset_id in argv[argv.index("--only") + 1].split(",") if asset_id]
    if "--res" in argv:
        options.preview_resolution = int(argv[argv.index("--res") + 1])
    return options


def read_previous_manifest_assets():
    """The "assets" part of the manifest an earlier run left in out/; empty when there is none to read."""
    if not os.path.exists(MANIFEST_PATH):
        return {}
    try:
        with open(MANIFEST_PATH, "r", encoding="utf-8") as fh:
            return json.load(fh).get("assets", {})
    except Exception:
        return {}


def build_and_export(ids_to_build, generators, start_time):
    """Build each asset in an empty scene and export it to out/models.

    Returns {asset id: {"meta": ..., "notes": ...}}: what each generator wants recorded in the manifest."""
    generator_records = {}
    for asset_id in ids_to_build:
        common.reset_scene()
        asset = generators[asset_id]()
        assert asset.id == asset_id, (asset.id, asset_id)
        common.finalize(asset)
        common.export_glb(os.path.join(MODELS_DIR, asset_id + ".glb"))
        generator_records[asset_id] = {"meta": asset.meta, "notes": asset.notes}
        print("built %-26s %.1fs" % (asset_id, time.time() - start_time))
    return generator_records


def verify_and_render(all_ids, ids_to_build, generator_records, previous_assets, options):
    """Verify the exported file of every asset, and render a preview of the ones that were just built.

    Returns (assets, failures): the manifest entry of each asset, and the contract violations by asset id."""
    assets = {}
    failures = {}
    for asset_id in all_ids:
        path = os.path.join(MODELS_DIR, asset_id + ".glb")
        if not os.path.exists(path):
            failures[asset_id] = ["GLB missing"]
            continue
        entry, errors, (root, objects) = verify.verify(asset_id, path)
        entry["bytes"] = os.path.getsize(path)
        # Meta and notes come from the generator. With --only it did not run for every asset: the others keep
        # what the previous manifest says.
        record = generator_records.get(asset_id) or {"meta": previous_assets.get(asset_id, {}).get("meta", {}),
                                                     "notes": previous_assets.get(asset_id, {}).get("notes", [])}
        entry["meta"] = record["meta"]
        entry["notes"] = record["notes"]
        assets[asset_id] = entry
        if errors:
            failures[asset_id] = errors
        if options.should_render_previews and asset_id in ids_to_build:
            preview.render_asset(asset_id, root, objects, PREVIEWS_DIR, options.preview_resolution)
        print("verified %-26s tris=%-5d %s" % (asset_id, entry["triangles"], "OK" if not errors else "FAIL"))
    return assets, failures


def write_manifest(assets, failures):
    palette = {}
    for material_name, (hex_color, roughness, metallic) in common.PALETTE.items():
        palette[material_name] = {"hex": hex_color,
                                  "linear": [round(channel, 5) for channel in common.hex_to_linear(hex_color)],
                                  "roughness": roughness, "metallic": metallic}
    manifest = {
        "generator": "tools/blender/build_all.py",
        "axes": "glTF: +Y up, right handed, front of characters toward +Z, units metres",
        "vertex_color": "COLOR_0 = baked ambient occlusion tint, multiply over base colour",
        "palette": palette,
        "assets": assets,
        "failures": failures,
    }
    with open(MANIFEST_PATH, "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, indent=1)


def render_overviews(all_ids, assets, failures, options):
    """The contact sheets and, unless something failed or --no-beauty was given, the beauty shots."""
    preview.contact_sheets(PREVIEWS_DIR, all_ids)
    if options.should_render_beauty_shots and not failures:
        preview.beauty_structure(MODELS_DIR, os.path.join(PREVIEWS_DIR, "beauty_structure.png"), assets)
        preview.beauty_lineup(MODELS_DIR, os.path.join(PREVIEWS_DIR, "beauty_lineup.png"))
        preview.vertex_color_sheet(MODELS_DIR, os.path.join(PREVIEWS_DIR, "sheet_vertex_colors.png"))


def main():
    options = parse_options()
    os.makedirs(MODELS_DIR, exist_ok=True)
    os.makedirs(PREVIEWS_DIR, exist_ok=True)
    generators = generators_by_id()
    all_ids = list(contract.SPECS)
    ids_to_build = options.only_ids if options.only_ids else all_ids
    for asset_id in ids_to_build:
        if asset_id not in generators:
            raise SystemExit("unknown asset id %r" % asset_id)
    previous_assets = read_previous_manifest_assets()
    start_time = time.time()
    generator_records = build_and_export(ids_to_build, generators, start_time)
    assets, failures = verify_and_render(all_ids, ids_to_build, generator_records, previous_assets, options)
    write_manifest(assets, failures)
    if options.should_render_previews:
        render_overviews(all_ids, assets, failures, options)
    print("total %.1fs" % (time.time() - start_time))
    if failures:
        print("\n==================== CONTRACT VIOLATIONS ====================")
        for asset_id, errors in failures.items():
            for error in errors:
                print("  %-26s %s" % (asset_id, error))
        raise SystemExit(1)
    print("ALL %d ASSETS PASS THE CONTRACT" % len(assets))
    if options.should_install:
        names_written = (install_files(MODELS_DIR, INSTALL_DIR, [asset_id + ".glb" for asset_id in all_ids])
                         + install_files(OUT_DIR, INSTALL_DIR, [MANIFEST_NAME]))
        print("installed %d files in %s (%d changed)" % (len(all_ids) + 1, INSTALL_DIR, len(names_written)))


main()
