# Hyprvoice push-to-talk installer (Omarchy / Arch + Hyprland)

A one-shot installer + Claude Code skill that gets you push-to-talk speech-to-text on Omarchy or vanilla Arch with Hyprland. Hold a key, speak, release — text auto-types at your cursor. Fully offline via local Whisper. Lifetime free, no API keys, no subscription.

## Quick install (no Claude needed)

```bash
git clone https://github.com/Mudit7715/Hypervoice.git
cd Hypervoice
bash scripts/install.sh
```

Then run the interactive onboarding wizard (it cannot be automated — see [Why](#why-this-is-not-a-one-line-install) below):

```bash
hyprvoice onboarding
# Voice Model Provider → Whisper.cpp (local)
# Voice Model → large-v3-turbo
# At the final screen, select "Save & Exit" (NOT Esc / Ctrl-C — that loses the config)

# Apply the long-text-duplication fix — either rerun the script (it's idempotent
# and patches an existing config) or run this one-liner:
sed -i 's/backends = \["ydotool", "wtype", "clipboard"\]/backends = ["wtype", "ydotool", "clipboard"]/' ~/.config/hyprvoice/config.toml

systemctl --user enable --now hyprvoice.service
```

Test: open any text field, hold **SUPER + R**, speak a long sentence (50+ words), release. The text should appear once, instantly.

## Install via Claude Code (as a skill)

If your friend is on Claude Code, drop the skill into their skills directory:

```bash
git clone https://github.com/Mudit7715/Hypervoice.git ~/.claude/skills/hyprvoice-install
```

Then in a Claude Code session, they can just say *"install hyprvoice"* or *"set up push-to-talk on my Omarchy laptop"* and Claude will walk them through it using this skill.

## What gets installed

| Component | Source | Purpose |
|---|---|---|
| `hyprvoice-bin` | AUR | The daemon + CLI |
| `whisper.cpp` 1.8.4+ | AUR (source build) | Local transcription engine |
| `libggml-git` | AUR | Tensor library backing whisper |
| `ydotool` | extra | Wayland text injection |
| `wl-clipboard` | extra | Clipboard interop |
| `pipewire` | extra | Audio capture |
| `large-v3-turbo` Whisper model | huggingface | 1.6 GB transcription model |

Plus a Hyprland keybind (`SUPER+R` by default) and a systemd user service.

## Customising

The script reads three env vars:

```bash
WHISPER_MODEL=base.en bash scripts/install.sh        # 142 MB, low-spec machines
HYPR_KEY="SUPER, V" bash scripts/install.sh           # change the hotkey
HYPR_BINDINGS=/path/to/file bash scripts/install.sh   # non-standard config layout
```

Available Whisper models: `tiny.en` / `base.en` / `small.en` / `medium.en` (English-only), `tiny` / `base` / `small` / `medium` (multilingual), `large-v1` / `large-v2` / `large-v3` (~3 GB best accuracy), `large-v3-turbo` (recommended).

## Why this is not a one-line install

The `hyprvoice onboarding` command is an interactive terminal wizard that writes `~/.config/hyprvoice/config.toml`. There is no flag to skip it. You **must** run it yourself and navigate to the final **"Save & Exit"** menu — pressing Esc or Ctrl-C exits without saving, and the daemon will fail to start with `config not found`.

The script handles the other 99%. The wizard is the last 30 seconds.

## Known issues (auto-fixed by the script)

- **Homebrew `ggml` ABI conflict.** If you have Homebrew installed with an old `ggml` formula, `whisper-cli` segfaults at runtime due to RUNPATH precedence between Homebrew's `libggml.so` and Arch's `libggml-git`. The script detects this and runs `brew upgrade ggml` to align versions.
- **Long sentences typed twice.** The default `[injection]` backend order puts `ydotool` first. `ydotool` types one keystroke at a time via `uinput` and is too slow to finish long transcriptions within its 5s timeout — the daemon kills it mid-paste and falls back to `wtype`, which retypes the full text. The script reorders to `["wtype", "ydotool", "clipboard"]` so `wtype` (instant Wayland virtual keyboard) is primary. Re-run the script after `hyprvoice onboarding` to apply the patch, or use the inline `sed` one-liner above.
- **Sudo timeout during long compile.** `whisper.cpp` compiles from source and runs a long test suite — total 5-15 min. Sudo's default cache is ~5 min, so the install may re-prompt mid-build. The script keeps a background sudo-refresh loop alive to prevent this.
- **Stale Omarchy mirror.** If you see `failed retrieving file 'openblas-*.pkg.tar.zst' ... 404`, run `sudo pacman -Syu` first to refresh.

Full troubleshooting: [`references/troubleshooting.md`](references/troubleshooting.md).

## What this is built on top of

[Hyprvoice](https://github.com/LeonardoTrapani/hyprvoice) by Leonardo Trapani — the actual voice-typing tool. This repo just packages the install for Omarchy and bakes in the gotchas we hit.

## Scope

- ✅ Omarchy / Arch Linux + Hyprland on Wayland
- ❌ X11 (Hyprvoice does not support X11)
- ❌ Ubuntu / Fedora / Debian (the install steps differ — fork and adapt, or use the upstream Hyprvoice repo directly)

## License

Same as upstream Hyprvoice (MIT). The installer script and Claude Code skill in this repo are MIT-licensed.
