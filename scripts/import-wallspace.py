#!/usr/bin/env python3
"""Copy wallpapers Wallspace already has on this Mac (its cache) into the Driftlight library.
Titles come from Wallspace's own liked/recent lists. Only local files are copied: nothing is downloaded.
Wallspace clears this cache daily, so run it soon after downloading something there.

A seen-list (wallspace-seen.json next to the library) remembers every wallpaper already offered, so one you
delete from the library is not brought back by the next run. The first run only records what is there now.
  --all   ignore the seen-list and import every cached wallpaper that is missing from the library"""
import json, os, plistlib, shutil, sys

home = os.path.expanduser("~")
lib = os.environ.get("HUSS_LIB", f"{home}/Library/Application Support/Driftlight/Library")
seen_path = os.path.join(os.path.dirname(lib), "wallspace-seen.json")
cache = f"{home}/Library/Caches/Wallspace"
VIDEO = (".mp4", ".mov", ".m4v")
import_all = "--all" in sys.argv

titles = {}
try:
    prefs = plistlib.load(open(f"{home}/Library/Preferences/wallspace.app.plist", "rb"))
    for k in ("likedWallpapersModels", "recentsWallpapersModels"):
        for m in json.loads(prefs.get(k, b"[]")):
            titles[str(m.get("key"))] = m.get("title")
except Exception as e:
    print("note: could not read Wallspace titles:", e, file=sys.stderr)

cached = {}  # key -> source file
for sub in ("Wallpapers", "videos"):
    d = f"{cache}/{sub}"
    for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if f.lower().endswith(VIDEO):
            cached.setdefault(os.path.splitext(f)[0], f"{d}/{f}")

os.makedirs(lib, exist_ok=True)
try:
    seen = set(json.load(open(seen_path)))
    first_run = False
except (OSError, ValueError):
    first_run = True
    # baseline: everything cached or already in the library counts as seen, so nothing gets resurrected
    seen = set(cached) | {n[len("wallspace-"):] for n in os.listdir(lib) if n.startswith("wallspace-")}

copied = 0
if not first_run or import_all:
    for key, src in cached.items():
        name = f"wallspace-{key}"
        dst = f"{lib}/{name}"
        if os.path.exists(dst) or (key in seen and not import_all):
            continue
        os.makedirs(dst)
        shutil.copy2(src, f"{dst}/loop.mp4")
        json.dump({"title": titles.get(key) or name, "type": "video", "file": "loop.mp4"}, open(f"{dst}/project.json", "w"))
        print("imported:", titles.get(key) or name)
        copied += 1
seen |= set(cached)
json.dump(sorted(seen), open(seen_path, "w"))

if first_run and not import_all:
    print(f"first run: marked {len(seen)} wallpapers as seen, nothing imported. Use --all to import them anyway.")
else:
    print(f"{copied} imported; {len(titles)} titles known; others in your liked list are remote and were not fetched")
