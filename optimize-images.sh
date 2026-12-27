#!/usr/bin/env bash
set -euo pipefail

shopt -s nullglob
for img in static/*.{png,jpg,jpeg}; do
  out="static/$(basename "${img%.*}").avif"
  magick "$img" -auto-orient -resize '1440x>' -depth 8 -strip png:- |
    avifenc --stdin --input-format png \
      --ignore-exif --ignore-xmp --ignore-icc \
      -q:u 70 -s 4 -j all \
      -o "$out"
  rm "$img"
done
