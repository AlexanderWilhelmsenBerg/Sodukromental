#!/usr/bin/env bash
# Pack the four illustrated civic ornaments onto the same grid as the core village.
# Requires ImageMagick 7 and Python 3 with Pillow (shared native art palette).
set -euo pipefail

art_dir="$(cd "$(dirname "$0")" && pwd)"
root_dir="$(cd "$art_dir/../.." && pwd)"
output_dir="$root_dir/assets/colony/buildings"
source_image="$art_dir/source/civic-buildings.png"
scratch_dir="$(mktemp -d)"
trap 'rm -rf "$scratch_dir"' EXIT

cd "$art_dir"
mapfile -t colors < <(python3 -c 'from draw_core_buildings import PALETTE; print("\n".join("xc:" + v for v in PALETTE.values() if len(v) == 7))')
magick "${colors[@]}" +append "$scratch_dir/swatches.png"

for index in 0 1 2 3; do
  x_offset=$((index % 2 * 627))
  y_offset=$((index / 2 * 627))
  sprite="$scratch_dir/$index"
  magick "$source_image" -crop "627x627+${x_offset}+${y_offset}" +repage \
    -channel A -threshold 50% +channel -trim +repage -filter Box -resize 44x40 \
    -channel RGB -unsharp 0x0.7+1.1+0.02 +channel -gravity South -background none -extent 48x44 -gravity North -extent 48x48 "$sprite.miff"
  magick "$sprite.miff" -alpha extract -threshold 48% "$sprite-mask.png"
  magick "$sprite.miff" -alpha off +dither -remap "$scratch_dir/swatches.png" \
    "$sprite-mask.png" -compose CopyOpacity -composite "$sprite.png"
done
magick "$scratch_dir/0.png" "$scratch_dir/1.png" +append "$scratch_dir/top.png"
magick "$scratch_dir/2.png" "$scratch_dir/3.png" +append "$scratch_dir/bottom.png"
magick "$scratch_dir/top.png" "$scratch_dir/bottom.png" -append -strip \
  -define png:exclude-chunks=date,time "PNG32:$output_dir/civic.png"
