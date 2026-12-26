# Dell XPS 15 9520 Linux Audio Fix

EasyEffects preset for the built-in speakers on Dell XPS 15 9520 under Linux.
Reconstructed from the Waves MaxxAudio Pro 5.0.59.0 tuning extracted from the
Windows install on this laptop.

Tested with: Ubuntu 26.04, KDE Plasma/Wayland, PipeWire 1.6.2, WirePlumber
0.5.13, EasyEffects 8.1.2, Realtek ALC289 (1028:0b19).

## Requirements

- PipeWire + WirePlumber, EasyEffects 8.x, systemd user session
- python3, pactl
- apt-get + dpkg-deb if Calf LV2 is not installed system-wide (Calf runtime
  libraries must already be present; otherwise `sudo apt install calf-plugins`)

## Install

```bash
cd xps-9520-linux-audio
./install.sh
```

Runs as user, no sudo. Stops any running EasyEffects process, then installs:

- `presets/XPS15-MaxxBass.json` and `presets/Blank.json` into
  `~/.local/share/easyeffects/output/`
- autoload rules for detected devices: Speakers -> `XPS15-MaxxBass`,
  headphones and other sink routes -> `Blank`
- EasyEffects settings in `~/.config/easyeffects/db/easyeffectsrc`:
  `processAllOutputs=true`, output autoload fallback enabled with preset `Blank`
- systemd user unit `~/.config/systemd/user/easyeffects.service`
- Calf LV2 into `~/.lv2/calf.lv2` if missing system-wide

Select Built-in Audio Analog Stereo (Speakers port) as the output device in
sound settings. Verify:

```bash
easyeffects -a output
```

## Usage

```bash
easyeffects -l Blank              # bypass
easyeffects -l XPS15-MaxxBass     # tuned preset
```

Preset file: `~/.local/share/easyeffects/output/XPS15-MaxxBass.json`.
Apply changes with `systemctl --user restart easyeffects`.

| Change | Where (current -> suggested) |
|---|---|
| Bass level | EQ 121 Hz / 160 Hz gain, Bass Enhancer `amount` (5.3 dB) |
| Highs | `limiter.threshold` (-2 -> -3 dB), EQ hi-shelf 10.9 kHz (+2.52 -> +1.5 dB) |
| Volume | `equalizer.output-gain` (-3 dB) |

## Reverse engineering

Source: Windows partition, read-only. Waves MaxxAudio Pro for Dell 2022
5.0.59.0 (Waves APO 8.2.0.16933).

- `MaxxAudio_Data.cab` in DriverStore is encrypted. Decrypted copy found in
  `C:\Users\<user>\AppData\Local\Temp\MaxxAudio_Data.cab`: 299 files, including
  285 `.mps` presets in BPAM format. Wrote a parser for chunks, objects and
  param IDs.
- `DeployTable.ini`: `SUBSYS_10280B19` -> `Fiorano_ADL_MAPro11_DSP_{MFX,EFX,SFX}_Render.mps`.
- Live values from registry: Speakers endpoint `{6c376d7a...}`,
  `FxProperties`. MFX `Default` object, 1088 of 1095 ids match (runtime trims).
  No user tweaks, NX 3D off.
- MFX EQ, 9 active biquads, copied 1:1:

| Type | Freq | Gain | Q |
|---|---:|---:|---:|
| Bell | 66 Hz | -7.1 dB | 3.0 |
| Bell | 121 Hz | +4.2 dB | 0.42 |
| Bell | 160 Hz | +6.0 dB | 4.0 |
| Bell | 212 Hz | -5.7 dB | 3.0 |
| Bell | 256 Hz | +0.5 dB | 3.0 |
| Bell | 640 Hz | +1.7 dB | 3.0 |
| Bell | 745 Hz | +0.9 dB | 0.4 |
| Bell | 835 Hz | -4.1 dB | 0.4 |
| Hi-shelf | 10 932 Hz | +2.52 dB | 1.414 |

- MaxxBass: `CMaxxBassSt` in `MaxxAudioRender64.dll` (RTTI + strings). Param
  names from the registration table in code. Enabled in live MFX:
  `INTENSITY` 29, `FREQUENCY` 62.8 Hz, `BYPASS` 1, ratios 0.46 / 0.59 / 3.16 /
  11.16 / 0.18, `AMOUNT` 1.0, `WIDEBAND` 1. Disabled in EFX, SFX, second MFX
  and `Master Off`.
- MaxxBass -> Calf Bass Enhancer (heuristic): `amount` 5.3 dB, `harmonics` 8.5,
  `scope` 198.4 Hz (= 62.8 x 3.16), `floor` 28.9 Hz (= 62.8 x 0.46),
  input/output gain -6 / +6 dB.
- Other blocks active in live MFX are not modeled: MaxxHF (intensity 29, 15.2
  kHz), Maxx3D stereo (intensity 12), MaxxVolume/leveler (curve 2, threshold
  -18 dB, attack 781 ms, release 2001 ms) + compressor (ratio 4.08, threshold
  -12 dB, attack 88 ms, release 577 ms), 8-band dynamics, SmartAmp, Varislope
  Xover. The multiband compressor and limiter in the preset are approximations.
- Not used: EFX speaker protection banks (made mids hollow when applied as
  playback EQ; excluded by ear), NX 3D (off on Windows), Realtek EFX layer (not
  reversed).

## Files

- `presets/XPS15-MaxxBass.json`: speaker preset
- `presets/Blank.json`: no-op preset for headphones, Bluetooth and fallback
  (required, otherwise those outputs inherit the speaker preset)
- `install.sh`, `uninstall.sh`
- `systemd/easyeffects.service.in`
- `LICENSE` (MIT)

## Uninstall

```bash
./uninstall.sh                 # remove service, presets, autoload rules; reset processAllOutputs and fallback
./uninstall.sh --remove-calf   # also remove ~/.lv2/calf.lv2 if installed by this repo
```
