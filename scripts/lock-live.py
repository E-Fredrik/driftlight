#!/usr/bin/env python3
"""Offer Driftlight wallpapers to macOS as aerials, the only video macOS plays on the lock screen.

usage: lock-live.py [library folder name]   add one (default: the wallpaper Driftlight shows now)
       lock-live.py --remove                take out everything this script added
Then pick it once in System Settings > Wallpaper, under "Driftlight".
Undocumented Apple files: a macOS update may rewrite the manifest. Run this again if the wallpaper vanishes.
HUSS_LIB and HUSS_AERIALS override the two folders (used for testing).
"""
import json, os, pathlib, shutil, subprocess, sys, tempfile, uuid

HOME = pathlib.Path.home() / "Library/Application Support"
LIB = pathlib.Path(os.environ.get("HUSS_LIB", HOME / "Driftlight/Library"))
AERIALS = pathlib.Path(os.environ.get("HUSS_AERIALS", HOME / "com.apple.wallpaper/aerials"))
MANIFEST = AERIALS / "manifest/entries.json"
SECONDS = 60


def uid(s):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "driftlight:" + s)).upper()


CATEGORY, SUBCATEGORY = uid("category"), uid("subcategory")


def files(asset_id):
    return AERIALS / f"videos/{asset_id}.mov", AERIALS / f"thumbnails/{asset_id}.png"


def write_manifest(data):
    backup = MANIFEST.with_name("entries.before-driftlight.json")
    if not backup.exists():
        shutil.copy2(MANIFEST, backup)
    tmp = MANIFEST.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1))
    os.replace(tmp, MANIFEST)


def without_ours(data, asset_id=None):
    data["assets"] = [a for a in data["assets"]
                      if CATEGORY not in a["categories"] or (asset_id and a["id"] != asset_id)]
    data["categories"] = [c for c in data["categories"] if c["id"] != CATEGORY]
    return data


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-y", "-v", "error", *map(str, args)], check=True)


def add(name):
    item = LIB / name
    if pathlib.Path(name).name != name or not (item / "project.json").is_file():
        sys.exit(f"no such wallpaper in the library: {name}")
    project = json.loads((item / "project.json").read_text())
    if project.get("type") != "video":
        sys.exit("only video wallpapers can play on the lock screen")
    source, title, asset_id = item / project["file"], project.get("title") or name, uid(name)
    data = json.loads(MANIFEST.read_text())
    video, thumb = files(asset_id)
    fit = "scale=3840:2160:force_original_aspect_ratio=increase,crop=3840:2160"
    with tempfile.TemporaryDirectory(dir=AERIALS) as tmp:
        tmp = pathlib.Path(tmp)
        ffmpeg("-stream_loop", -1, "-i", source, "-t", SECONDS, "-an", "-vf", fit, "-c:v", "hevc_videotoolbox",
               "-profile:v", "main10", "-pix_fmt", "p010le", "-b:v", "8M", "-tag:v", "hvc1",
               "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", tmp / "v.mov")
        ffmpeg("-i", source, "-frames:v", 1, "-vf", "scale=214:130:force_original_aspect_ratio=increase,crop=214:130", tmp / "t.png")
        os.replace(tmp / "v.mov", video)
        os.replace(tmp / "t.png", thumb)
    data = without_ours(data, asset_id)
    preview = thumb.as_uri()
    data["assets"].append({
        "accessibilityLabel": title, "categories": [CATEGORY], "id": asset_id, "includeInShuffle": False,
        "localizedNameKey": title, "pointsOfInterest": {}, "preferredOrder": 0, "previewImage": preview,
        "shotID": "DRIFTLIGHT_" + asset_id[:8], "showInTopLevel": True, "subcategories": [SUBCATEGORY],
        "url-4K-SDR-240FPS": video.as_uri()})
    shared = {"localizedNameKey": "Driftlight", "localizedDescriptionKey": "Driftlight", "preferredOrder": -1,
              "previewImage": preview, "representativeAssetID": asset_id}
    data["categories"].append({"id": CATEGORY, **shared, "subcategories": [{"id": SUBCATEGORY, **shared}]})
    write_manifest(data)
    print(f"added \"{title}\" ({video.stat().st_size / 1e6:.0f} MB)")


def remove():
    data = json.loads(MANIFEST.read_text())
    ours = [a["id"] for a in data["assets"] if CATEGORY in a["categories"]]
    write_manifest(without_ours(data))
    for f in (f for i in ours for f in files(i)):
        f.unlink(missing_ok=True)
    print(f"removed {len(ours)}")


if __name__ == "__main__":
    if not MANIFEST.is_file():
        sys.exit("macOS has no aerial list yet: open System Settings > Wallpaper once, then run this again")
    if sys.argv[1:] == ["--remove"]:
        remove()
    else:
        add(sys.argv[1] if len(sys.argv) > 1 else subprocess.run(
            ["defaults", "read", "dev.driftlight.app", "current"], capture_output=True, text=True).stdout.strip() or sys.exit("name a wallpaper"))
