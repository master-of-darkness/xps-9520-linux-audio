#!/usr/bin/env bash
# Dell XPS 15 9520 Linux audio fix - rootless uninstaller.
#
# Stops and removes the systemd user service, the preset files and autoload
# rules installed by install.sh, and turns off processAllOutputs.
# Use --remove-calf to also delete the user-local Calf LV2 bundle.
set -euo pipefail

UNIT_DIR="$HOME/.config/systemd/user"
UNIT_NAME="easyeffects.service"
PRESET_DIR="$HOME/.local/share/easyeffects/output"
AUTOLOAD_DIR="$HOME/.local/share/easyeffects/autoload/output"
DB_RC="$HOME/.config/easyeffects/db/easyeffectsrc"
CALF_DIR="$HOME/.lv2/calf.lv2"
CALF_MARKER=".installed-by-xps-9520-audiofix"

REMOVE_CALF=0
for arg in "$@"; do
    case "$arg" in
        --remove-calf) REMOVE_CALF=1 ;;
        -h|--help)
            echo "Usage: $0 [--remove-calf]"
            exit 0
            ;;
        *)
            echo "unknown argument: $arg" >&2
            exit 2
            ;;
    esac
done

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }

say "Stopping and removing the service"
systemctl --user disable --now "$UNIT_NAME" >/dev/null 2>&1 || true
pkill -x easyeffects 2>/dev/null || true
# EasyEffects saves its settings on exit; wait until the process is gone
# before editing easyeffectsrc below.
for _ in $(seq 1 50); do
    pgrep -x easyeffects >/dev/null 2>&1 || break
    sleep 0.1
done
rm -f "$UNIT_DIR/$UNIT_NAME"
for d in "$UNIT_DIR"/*.wants; do
    if [ -L "$d/$UNIT_NAME" ]; then
        rm -f "$d/$UNIT_NAME"
    fi
done
systemctl --user daemon-reload 2>/dev/null || true
echo "  removed $UNIT_NAME"

say "Removing presets and autoload rules"
python3 - "$AUTOLOAD_DIR" <<'PY'
import json
import os
import sys

d = sys.argv[1]
ours = {"XPS15-MaxxBass", "Blank"}
if os.path.isdir(d):
    for name in sorted(os.listdir(d)):
        if not name.endswith(".json"):
            continue
        path = os.path.join(d, name)
        try:
            with open(path) as f:
                data = json.load(f)
        except Exception:
            continue
        if data.get("preset-name") in ours:
            os.remove(path)
            print(f"  removed: {path}")
PY
for preset in XPS15-MaxxBass Blank; do
    f="$PRESET_DIR/$preset.json"
    if [ -f "$f" ]; then
        rm -f "$f"
        echo "  removed: $f"
    fi
done

if [ -f "$DB_RC" ]; then
    python3 - "$DB_RC" <<'PY'
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
lines = p.read_text().splitlines()


def section_bounds(lines, group):
    header = f"[{group}]"
    try:
        i = lines.index(header)
    except ValueError:
        return None
    j = i + 1
    while j < len(lines) and not lines[j].startswith("["):
        j += 1
    return i, j


def set_key(lines, group, key, value):
    bounds = section_bounds(lines, group)
    if bounds is None:
        return lines
    i, j = bounds
    for k in range(i + 1, j):
        if lines[k].split("=", 1)[0].strip() == key:
            lines[k] = f"{key}={value}"
            return lines
    lines.insert(j, f"{key}={value}")
    return lines


def del_key(lines, group, key):
    bounds = section_bounds(lines, group)
    if bounds is None:
        return lines
    i, j = bounds
    return [l for k, l in enumerate(lines) if not (i < k < j and l.split("=", 1)[0].strip() == key)]


lines = del_key(lines, "StreamOutputs", "processAllOutputs")
lines = set_key(lines, "EffectsPipelines", "processAllOutputs", "false")
lines = del_key(lines, "Presets", "outputAutoloadingUsesFallback")
lines = del_key(lines, "Presets", "outputAutoloadingFallbackPreset")
if section_bounds(lines, "Window") is not None:
    lines = set_key(lines, "Window", "outputAutoloadingUsesFallback", "false")
    lines = set_key(lines, "Window", "outputAutoloadingFallbackPreset", "")
p.write_text("\n".join(lines).rstrip() + "\n")
print("  processAllOutputs=false, autoload fallback off")
PY
fi

say "Calf LV2"
if [ "$REMOVE_CALF" -eq 1 ]; then
    if [ -f "$CALF_DIR/$CALF_MARKER" ]; then
        rm -rf "$CALF_DIR"
        echo "  removed local Calf: $CALF_DIR"
    else
        echo "  $CALF_DIR was not installed by this repo; left untouched"
    fi
elif [ -d "$CALF_DIR" ]; then
    echo "  kept: $CALF_DIR (remove with: $0 --remove-calf)"
fi

say "Done"
echo "  Other EasyEffects settings in ~/.config/easyeffects and ~/.local/share/easyeffects were not removed."
