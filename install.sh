#!/usr/bin/env bash
# Dell XPS 15 9520 Linux audio fix - rootless installer.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRESET_DIR="$HOME/.local/share/easyeffects/output"
AUTOLOAD_DIR="$HOME/.local/share/easyeffects/autoload/output"
DB_DIR="$HOME/.config/easyeffects/db"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_NAME="easyeffects.service"
STATE_DIR="$HOME/.local/state/xps-9520-audiofix"
SPEAKER_PRESET="XPS15-MaxxBass"
HEADPHONE_PRESET="Blank"
CALF_MARKER=".installed-by-xps-9520-audiofix"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

stop_easyeffects() {
    systemctl --user stop easyeffects.service 2>/dev/null || true
    pkill -x easyeffects 2>/dev/null || true
    for _ in $(seq 1 50); do
        pgrep -x easyeffects >/dev/null 2>&1 || return 0
        sleep 0.1
    done
    return 0
}

# ---------------------------------------------------------------- checks ----
say "Checking environment"
for cmd in pactl python3 systemctl; do
    command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
EE_BIN="$(command -v easyeffects || true)"
[ -n "$EE_BIN" ] || die "EasyEffects is not installed (sudo apt install easyeffects)"
EE_VER="$("$EE_BIN" --version 2>/dev/null | head -1 || true)"
echo "  easyeffects: $EE_BIN ${EE_VER:+($EE_VER)}"

MODEL="$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)"
echo "  laptop:      $MODEL"
if [ "$MODEL" != "XPS 15 9520" ]; then
    warn "this preset is tuned for the XPS 15 9520 (ALC289, 2+2 speakers); sound may differ on other models"
fi

if ! pactl info >/dev/null 2>&1; then
    die "PipeWire/PulseAudio is not responding (check XDG_RUNTIME_DIR and that PipeWire is running)"
fi
if ! systemctl --user show-environment >/dev/null 2>&1; then
    die "systemd --user is not available in this session"
fi

# ------------------------------------------------------------- Calf LV2 ----
say "Calf LV2 (Bass Enhancer)"
system_has_calf() {
    local d
    for d in /usr/lib/x86_64-linux-gnu/lv2 /usr/lib/lv2 /usr/lib64/lv2 /usr/local/lib/lv2; do
        [ -e "$d/calf.lv2/calf.so" ] && return 0
    done
    return 1
}

install_calf_local() {
    local dest="$HOME/.lv2/calf.lv2"
    if [ -f "$dest/manifest.ttl" ] && [ -f "$dest/calf.so" ]; then
        echo "  already installed: $dest"
        return 0
    fi
    command -v apt-get >/dev/null && command -v dpkg-deb >/dev/null \
        || die "apt-get/dpkg-deb not found: install Calf manually (sudo apt install calf-plugins)"
    local tmp deb bundle lib
    tmp="$(mktemp -d)"
    if ! (cd "$tmp" && apt-get download calf-plugins >/dev/null 2>&1); then
        rm -rf "$tmp"
        die "could not download calf-plugins (apt-get download). Internet or apt cache is needed, or install it system-wide: sudo apt install calf-plugins"
    fi
    deb="$(find "$tmp" -maxdepth 1 -type f -name 'calf-plugins_*.deb' -print -quit)"
    [ -n "$deb" ] || { rm -rf "$tmp"; die "calf-plugins package was not downloaded"; }
    dpkg-deb -x "$deb" "$tmp/root"
    bundle="$(find "$tmp/root" -type d -path '*/lv2/calf.lv2' -print -quit)"
    lib="$(find "$tmp/root" -type f -name 'libcalf.so' -print -quit)"
    if [ -z "$bundle" ] || [ -z "$lib" ]; then
        rm -rf "$tmp"
        die "Calf LV2 bundle not found inside the calf-plugins package"
    fi
    mkdir -p "$HOME/.lv2"
    rm -rf "$dest"
    cp -r "$bundle" "$dest"
    rm -f "$dest/calf.so" "$dest/calflv2gui.so"
    cp "$lib" "$dest/calf.so"
    if ldd "$dest/calf.so" 2>/dev/null | grep -q 'not found'; then
        ldd "$dest/calf.so" 2>/dev/null | grep 'not found' >&2 || true
        rm -rf "$tmp"
        die "Calf LV2 is missing shared libraries (see above). Install them or run: sudo apt install calf-plugins"
    fi
    touch "$dest/$CALF_MARKER"
    rm -rf "$tmp"
    echo "  installed locally (no sudo): $dest"
}

if system_has_calf; then
    echo "  system Calf LV2 found"
else
    install_calf_local
fi

# --------------------------------------------------------------- presets ----
say "Installing EasyEffects presets"
mkdir -p "$PRESET_DIR" "$AUTOLOAD_DIR" "$DB_DIR" "$UNIT_DIR"

backup_if_different() {
    local src="$1" dst="$2" bdir
    if [ -f "$dst" ] && ! cmp -s "$src" "$dst"; then
        bdir="$STATE_DIR/backup-$(date +%Y%m%d-%H%M%S)"
        mkdir -p "$bdir"
        cp "$dst" "$bdir/$(basename "$dst")"
        echo "  backup of previous file: $bdir/$(basename "$dst")"
    fi
}

for preset_file in "$REPO_DIR"/presets/*.json; do
    preset_name="$(basename "$preset_file")"
    backup_if_different "$preset_file" "$PRESET_DIR/$preset_name"
    cp "$preset_file" "$PRESET_DIR/$preset_name"
    echo "  $PRESET_DIR/$preset_name"
done

# ------------------------------------------------------------ autoload ------
say "Setting up per-route preset autoloading"
python3 - "$AUTOLOAD_DIR" "$SPEAKER_PRESET" "$HEADPHONE_PRESET" <<'PY'
import json
import os
import re
import subprocess
import sys

autoload_dir, speaker_preset, hp_preset = sys.argv[1:4]
out = subprocess.run(["pactl", "list", "sinks"], capture_output=True, text=True, check=True).stdout

sinks = []
cur = None
for line in out.splitlines():
    s = line.strip()
    if line.startswith("Sink #"):
        cur = {"name": "", "desc": "", "ports": []}
        sinks.append(cur)
    elif cur is not None:
        if s.startswith("Name:") and not cur["name"]:
            cur["name"] = s.split(":", 1)[1].strip()
        elif s.startswith("Description:") and not cur["desc"]:
            cur["desc"] = s.split(":", 1)[1].strip()
        else:
            m = re.match(r"^([a-z0-9-]+): (.+?) \(type: ([^,)]+)", s)
            if m:
                cur["ports"].append(m.group(2))

# Remove our own rules written by earlier runs, so rules for absent devices do
# not linger.
ours = {speaker_preset, hp_preset}
if os.path.isdir(autoload_dir):
    for fn in os.listdir(autoload_dir):
        if not fn.endswith(".json"):
            continue
        fp = os.path.join(autoload_dir, fn)
        try:
            with open(fp) as f:
                data = json.load(f)
        except Exception:
            continue
        if data.get("preset-name") in ours:
            os.remove(fp)

written = 0
for sk in sinks:
    name = sk["name"]
    if not name or name == "easyeffects_sink":
        continue
    ports = sk["ports"]
    rules = {}
    if name.startswith("alsa_output.") and "Speakers" in ports:
        # Built-in analog sink: process only the Speakers route.
        rules["Speakers"] = speaker_preset
        if "Headphones" in ports:
            rules["Headphones"] = hp_preset
    else:
        # Bluetooth and any other sinks stay unprocessed.
        for p in ports:
            if p in ("Headphones", "Speakers", "Speaker", "Headset"):
                rules[p] = hp_preset
    for route, preset in rules.items():
        safe_name = name.replace("/", "_")
        safe_route = route.replace("/", "_")
        path = os.path.join(autoload_dir, f"{safe_name}:{safe_route}.json")
        with open(path, "w") as f:
            json.dump(
                {
                    "device": name,
                    "device-description": sk["desc"],
                    "device-profile": route,
                    "preset-name": preset,
                },
                f,
                indent=4,
            )
            f.write("\n")
        print(f"  {name} [{route}] -> {preset}")
        written += 1

if written == 0:
    sys.exit("no suitable sink found (built-in speakers/headphones); check 'pactl list short sinks'")
PY

# -------------------------------------------------- EasyEffects settings ----
# EasyEffects must be stopped while we edit easyeffectsrc: on exit it saves
# its in-memory settings and would overwrite our changes.
say "EasyEffects settings (processAllOutputs + fallback)"
stop_easyeffects
python3 - "$DB_DIR/easyeffectsrc" "$HEADPHONE_PRESET" <<'PY'
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
fallback_preset = sys.argv[2]
lines = p.read_text().splitlines() if p.exists() else []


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
        lines.append(f"[{group}]")
        lines.append(f"{key}={value}")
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


# Any output device/route without an explicit rule (new Bluetooth headset,
# USB DAC, HDMI, ...) falls back to the unprocessed Blank preset.
# In EasyEffects' kcfg these keys belong to the [Window] group.
lines = del_key(lines, "StreamOutputs", "processAllOutputs")
lines = set_key(lines, "EffectsPipelines", "processAllOutputs", "true")
lines = del_key(lines, "Presets", "outputAutoloadingUsesFallback")
lines = del_key(lines, "Presets", "outputAutoloadingFallbackPreset")
lines = set_key(lines, "Window", "outputAutoloadingUsesFallback", "true")
lines = set_key(lines, "Window", "outputAutoloadingFallbackPreset", fallback_preset)

p.parent.mkdir(parents=True, exist_ok=True)
p.write_text("\n".join(lines).rstrip() + "\n")
print("  [EffectsPipelines] processAllOutputs=true")
print(f"  [Window] outputAutoloadingUsesFallback=true, outputAutoloadingFallbackPreset={fallback_preset}")
PY

# -------------------------------------------------------------- service -----
say "systemd user service"
LV2_PATH_VALUE="$HOME/.lv2:/usr/local/lib/lv2:/usr/lib/x86_64-linux-gnu/lv2:/usr/lib/lv2"
sed -e "s|@LV2_PATH@|$LV2_PATH_VALUE|g" \
    -e "s|@EXECUTABLE@|$EE_BIN|g" \
    "$REPO_DIR/systemd/easyeffects.service.in" > "$UNIT_DIR/$UNIT_NAME"
echo "  $UNIT_DIR/$UNIT_NAME"

systemctl --user daemon-reload
systemctl --user enable "$UNIT_NAME" >/dev/null 2>&1
systemctl --user restart "$UNIT_NAME"

for _ in $(seq 1 15); do
    systemctl --user is-active --quiet "$UNIT_NAME" && break
    sleep 1
done
if ! systemctl --user is-active --quiet "$UNIT_NAME"; then
    journalctl --user -u "$UNIT_NAME" -n 30 --no-pager >&2 || true
    die "service $UNIT_NAME failed to start"
fi
sleep 2

# The virtual sink must stay at unity gain; volume is controlled by the
# hardware sink (the system default), which stays where the user left it.
if pactl list short sinks | awk '{print $2}' | grep -qx easyeffects_sink; then
    pactl set-sink-mute easyeffects_sink 0 2>/dev/null || true
    pactl set-sink-volume easyeffects_sink 100% 2>/dev/null || true
fi
sleep 1

# ---------------------------------------------------------------- verify ----
say "Done"
echo "  service: $(systemctl --user is-active "$UNIT_NAME") (enabled: $(systemctl --user is-enabled "$UNIT_NAME" 2>/dev/null || echo '?'))"
echo "  preset:  $(timeout 10 "$EE_BIN" -a output 2>/dev/null | head -1 || echo '?')"
echo "  output:  $(pactl get-default-sink 2>/dev/null || echo '?')"

cat <<'EOF'

Next steps:
  - Select "Built-in Audio Analog Stereo" (Speakers route) in your sound settings
    or disconnect Bluetooth headphones. The XPS15-MaxxBass preset loads automatically.
  - A/B test:
      easyeffects -l Blank
      easyeffects -l XPS15-MaxxBass
  - Tweak: edit ~/.local/share/easyeffects/output/XPS15-MaxxBass.json and run
      systemctl --user restart easyeffects
  - Uninstall: ./uninstall.sh
EOF
