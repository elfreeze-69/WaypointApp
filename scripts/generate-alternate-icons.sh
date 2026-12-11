#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source="Design/WaypointGlassSource.jpg"
out="Waypoint/AppIcons"
test -f "$source"
mkdir -p "$out"
while read -r suffix pixels; do
  sips -s format png -z "$pixels" "$pixels" "$source" --out "$out/WaypointGlass$suffix.png" >/dev/null
  test -s "$out/WaypointGlass$suffix.png"
done <<'SIZES'
20x20 20
20x20@2x 40
20x20@3x 60
29x29 29
29x29@2x 58
29x29@3x 87
40x40 40
40x40@2x 80
40x40@3x 120
60x60@2x 120
60x60@3x 180
76x76 76
76x76@2x 152
83.5x83.5@2x 167
SIZES
