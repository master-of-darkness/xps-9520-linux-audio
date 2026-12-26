# Dell XPS 15 9520 Linux Audio Fix

EasyEffects preset for the built-in speakers on Dell XPS 15 9520 under Linux.
Reconstructed from the Waves MaxxAudio Pro 5.0.59.0 tuning extracted from the
Windows install on this laptop.

Tested with: Ubuntu 26.04, KDE Plasma/Wayland, PipeWire 1.6.2, WirePlumber
0.5.13, EasyEffects 8.1.2, Realtek ALC289 (1028:0b19).

## Requirements

- PipeWire + WirePlumber, EasyEffects 8.x
- python3, pactl, pw-play, parec
- apt-get + dpkg-deb if Calf LV2 is not installed system-wide

## Install

```bash
cd xps-9520-linux-audio
./install.sh
```

Runs as user, no sudo. Installs:

- `presets/XPS15-MaxxBass.json` and `presets/Blank.json` into
  `~/.local/share/easyeffects/output/`
- autoload rules: Speakers -> `XPS15-MaxxBass`, other outputs -> `Blank`
- systemd user unit `~/.config/systemd/user/easyeffects.service`
- Calf LV2 into `~/.lv2/calf.lv2` if missing system-wide

Select Built-in Audio Analog Stereo (Speakers) in sound settings. Verify:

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

| Change | Where |
|---|---|
| Bass level | EQ 121 Hz / 160 Hz gain, Bass Enhancer `amount` (11 dB) |
| Highs | `limiter.threshold` (-2 -> -3 dB), EQ hi-shelf 10.9 kHz (+2.52 -> +1.5 dB) |
| Volume | `equalizer.output-gain` (-3 dB) |

## Reverse engineering

Source: Windows partition, read-only. Waves MaxxAudio Pro for Dell 2022
5.0.59.0 (Waves APO 8.2.0.16933).

- `MaxxAudio_Data.cab` in DriverStore is encrypted. Decrypted copy found in
  `C:\Users\alex\AppData\Local\Temp\MaxxAudio_Data.cab`: 299 `.mps` presets in
  BPAM format. Wrote a parser for chunks, objects and param IDs.
- `DeployTable.ini`: `SUBSYS_10280B19` -> `Fiorano_ADL_MAPro11_DSP_{MFX,EFX,SFX}_Render.mps`.
- Live values from registry: Speakers endpoint `{6c376d7a...}`,
  `FxProperties`. MFX `Default` object, 1087 of 1095 params match. No user
  tweaks, NX 3D off.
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
- MaxxBass -> Calf Bass Enhancer: `amount` 11 dB, `harmonics` 3.0, `scope`
  198.4 Hz, `floor` 28.9 Hz, input/output gain -6 / +6 dB.
- Waves leveler and limiter params are not named in the binary: replaced with
  multiband compressor + limiter.
- Not used: EFX speaker protection (hollow mids, likely a detector, not
  playback EQ), NX 3D (off on Windows), Realtek EFX (not reversed).

## Files

- `presets/XPS15-MaxxBass.json`: speaker preset
- `presets/Blank.json`: no-op preset for headphones, Bluetooth and fallback
  (required, otherwise those outputs inherit the speaker preset)
- `install.sh`, `uninstall.sh`
- `systemd/easyeffects.service.in`
- `LICENSE` (MIT)

## Uninstall

```bash
./uninstall.sh                 # remove service, presets, autoload rules
./uninstall.sh --remove-calf   # also remove ~/.lv2/calf.lv2
```
