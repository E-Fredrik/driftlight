#!/usr/bin/env bash
# Turn an image, GIF or video into a seamless looping wallpaper in the Driftlight library.
# usage: make-loop.sh <input> [name] [seconds]
#   image -> slow breathing zoom that returns to its start frame (perfect loop)
#   video/gif longer than 6s -> last second cross-faded into the first (perfect loop)
#   video/gif 6s or shorter -> re-encoded as is (AVPlayerLooper repeats it; assumed already seamless)
# Output is H.264 1080p/1440p, 30 fps, no audio: hardware decoded, so low CPU and battery use.
set -euo pipefail
in="${1:?usage: make-loop.sh <input> [name] [seconds]}"
[ -f "$in" ] || { echo "no such file: $in" >&2; exit 1; }
name="${2:-$(basename "${in%.*}")}"
name="$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '_')"
secs="${3:-20}"
W="${W:-2560}" H="${H:-1440}" FPS=30
lib="${HUSS_LIB:-$HOME/Library/Application Support/Driftlight/Library}"
out="$lib/$name"
mkdir -p "$out"
enc=(-c:v libx264 -preset slow -crf 21 -pix_fmt yuv420p -an -movflags +faststart)

case "$(printf '%s' "${in##*.}" | tr A-Z a-z)" in
  jpg|jpeg|png|heic|webp|bmp|tiff)
    n=$((secs * FPS))
    ffmpeg -y -v error -loop 1 -i "$in" -frames:v "$n" -r "$FPS" \
      -vf "scale=$((W*3/2)):$((H*3/2)):force_original_aspect_ratio=increase,crop=$((W*3/2)):$((H*3/2)),zoompan=z='1.06+0.04*sin(2*PI*on/$n)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=1:s=${W}x${H}:fps=$FPS" \
      "${enc[@]}" "$out/loop.mp4"
    cp "$in" "$out/preview.${in##*.}" 2>/dev/null || true ;;
  *)
    d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$in")
    fit="scale='trunc(min($W,iw)/2)*2':-2,fps=$FPS"
    if awk "BEGIN{exit !($d > 6)}"; then
      x=1; t=$(awk "BEGIN{print $d - $x}")
      ffmpeg -y -v error -i "$in" -filter_complex \
        "[0:v]$fit,split[a][b];[a]trim=0:$t,setpts=PTS-STARTPTS[m];[b]trim=$t:$d,setpts=PTS-STARTPTS[t];[t][m]xfade=transition=fade:duration=$x:offset=0[v]" \
        -map "[v]" "${enc[@]}" "$out/loop.mp4"
    else
      ffmpeg -y -v error -i "$in" -vf "$fit" "${enc[@]}" "$out/loop.mp4"
    fi ;;
esac

printf '{"title":"%s","type":"video","file":"loop.mp4"}\n' "$name" > "$out/project.json"
echo "ok: $out ($(du -h "$out/loop.mp4" | cut -f1))"
