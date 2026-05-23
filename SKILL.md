---
name: hyprvoice-install
description: Install Hyprvoice push-to-talk speech-to-text on Omarchy / Arch + Hyprland. Use when the user wants offline voice dictation on Linux, hold-a-key-to-talk transcription, local Whisper voice typing, or asks "how do I get speech to text on my Arch / Omarchy / Hyprland laptop". Also triggers on "voice typing", "dictation", "whisper push to talk", "voice to text Linux", or anyone wanting a free lifetime alternative to SuperWhisper / Wispr Flow on Linux. Provides a one-shot installer script that handles AUR packages, whisper.cpp + model download, ydotool setup, the Hyprland keybind, and bakes in fixes for the Homebrew ggml ABI conflict, the onboarding Save-and-Exit gotcha, AND the long-text duplication caused by the default backend order putting slow ydotool ahead of fast wtype. Guides the user through the one interactive step that cannot be automated.
---

# Install Hyprvoice push-to-talk on Omarchy / Arch + Hyprland

This skill installs **Hyprvoice** — a local, lifetime-free, privacy-preserving push-to-talk speech-to-text tool — on machines running **Omarchy or vanilla Arch with Hyprland on Wayland**. The user holds a hotkey, speaks, releases, and the transcribed text auto-types at their cursor.

Everything runs offline via `whisper.cpp` with a local Whisper model. No API keys, no cloud, no subscription.

## When to use this

Trigger this skill when the user wants:
- Push-to-talk dictation / speech-to-text on Linux
- A free alternative to SuperWhisper / Wispr Flow / macOS dictation
- Local Whisper-based voice typing
- Voice input for their Hyprland desktop

If the user is on a non-Arch distro (Ubuntu, Fedora, etc.), tell them this skill is Arch-specific and they'll need to adapt the package manager calls — point them at the upstream repo: `https://github.com/leonardotrapani/hyprvoice`.

## Why the install can't be a single one-shot script

99% of the install is automatable. **One step isn't**: `hyprvoice onboarding` is an interactive terminal wizard that writes `~/.config/hyprvoice/config.toml`. There is no flag to skip it. The user **must** run it themselves, navigate to the final "Save & Exit" menu, and confirm — pressing Esc / Ctrl-C exits without saving, and the daemon will fail to start with `config not found`. This skill's job is to handle the automatable 99% via a script, then explicitly walk the user through the wizard.

## Workflow

### Step 1 — Preflight check

Before running anything, confirm the user's environment is supported. Read these and bail out if any fail:

```bash
# Must be Arch-based
[ -f /etc/arch-release ] || echo "Not Arch — this skill is Arch-only."

# Must have a Wayland session (Hyprvoice does not work on X11)
[ -n "$WAYLAND_DISPLAY" ] || echo "No Wayland session detected. Open a Hyprland session and try again."

# yay (or paru) must be installed for AUR access
command -v yay >/dev/null 2>&1 || command -v paru >/dev/null 2>&1 || echo "Install yay first: pacman -S yay"
```

If any check fails, tell the user what's wrong and don't proceed.

### Step 2 — Run the installer script

```
! bash ~/.claude/skills/hyprvoice-install/scripts/install.sh
```

Tell the user up front that the script will:
1. Refresh pacman databases (sudo prompt)
2. Install `ydotool`, `wl-clipboard`, `hyprvoice-bin`, and `whisper.cpp` (this compiles whisper.cpp + libggml from source — takes 5-15 minutes depending on CPU; the test suite at the end takes longest)
3. Detect & auto-fix the Homebrew ggml ABI conflict if Homebrew is installed with an old ggml
4. Download the Whisper model the user chose (default: `large-v3-turbo`, 1.6 GB)
5. Add the `SUPER+R` push-to-talk keybind to `~/.config/hypr/bindings.conf` (idempotent — re-running won't duplicate it)
6. Enable the `ydotool` user service (needed for text injection)
7. Reload Hyprland to apply the keybind

The script is **idempotent** — safe to re-run if something fails partway.

**Important — stay at the keyboard:** the script pre-authenticates sudo (`sudo -v`) so the password is cached for ~15 min, but the compile is long enough that you may need to enter it twice. If sudo times out mid-build, the script will tell the user to re-run.

### Step 3 — Run the interactive onboarding (user must do this)

After the script finishes, tell the user to run:

```
! hyprvoice onboarding
```

Walk them through the wizard explicitly:
1. **Voice Model Provider** → use arrow keys to highlight `Whisper.cpp (local)`, press Enter
2. **Voice Model** → highlight the model they downloaded (default: `large-v3-turbo`), press Enter
3. **LLM post-processing** → leave **disabled** (it's optional and needs a cloud API key — defeats the "lifetime free" purpose)
4. **Recording / Injection / Notification settings** → accept defaults unless the user has a reason to change them
5. At the **Configuration Summary** screen → highlight and press Enter on **"Save & Exit"**

The gotcha is real: if the wizard exits without hitting "Save & Exit", no config file is written, and the daemon will refuse to start. Verify after with:

```bash
ls ~/.config/hyprvoice/config.toml && echo "Config saved — good to go."
```

### Step 3.5 — Patch the injection backend order (fixes long-text duplication)

Onboarding writes the default `backends = ["ydotool", "wtype", "clipboard"]`. `ydotool` is slow (uinput, one keystroke at a time) — long transcriptions (~150+ chars) exceed its 5s timeout, the daemon kills it mid-paste, falls back to `wtype`, and the user sees the text twice (partial first paste + full second paste). Reorder so `wtype` is primary:

```
! sed -i 's/backends = \["ydotool", "wtype", "clipboard"\]/backends = ["wtype", "ydotool", "clipboard"]/' ~/.config/hyprvoice/config.toml
```

Or simply re-run `bash scripts/install.sh` — it detects an existing config and applies this patch automatically. `wtype` is instant and works in all native Wayland apps; `ydotool` stays in the list as a fallback for Xwayland apps (Slack desktop, many Electron apps). The daemon hot-reloads the config — no restart needed.

### Step 4 — Enable the daemon

```
! systemctl --user enable --now hyprvoice.service
! systemctl --user is-active hyprvoice.service
```

Expected output: `active`. If it says `failed` or `inactive`, look at `journalctl --user -u hyprvoice -n 30` — the most common reason is the config file from Step 3 was not saved.

### Step 5 — Test

Tell the user:
1. Click into any text field (terminal prompt, browser address bar, text editor)
2. **Hold `SUPER+R`**, speak (e.g. "hello world testing one two three"), **release**
3. Wait 1-5 seconds — text should auto-type at the cursor

If text appears: done.

If a `Hyprvoice Error` notification appears mentioning `whisper-cli failed: signal: segmentation fault`, this is the Homebrew ggml ABI conflict — the install script should have caught it, but if it didn't, see `references/troubleshooting.md`.

## Default choices in the script

The script defaults to:
- **Model:** `large-v3-turbo` (1.6 GB, near-best accuracy, runs well on GPU; falls back to CPU)
- **Hotkey:** `SUPER+R`
- **Onboarding:** local whisper-cpp, no LLM post-processing

If the user wants something different — smaller model for a low-spec machine, different hotkey — tell them they can either:
- Edit the variables at the top of `install.sh` before running, or
- Run the script with environment overrides: `WHISPER_MODEL=base.en HYPR_KEY="SUPER, V" bash install.sh`

Available models (printed by `hyprvoice model list --provider whisper-cpp`):
- `tiny.en` (75 MB) / `base.en` (142 MB) / `small.en` (466 MB) / `medium.en` (1.5 GB) — English only
- `tiny` / `base` / `small` / `medium` — multilingual
- `large-v1` / `large-v2` / `large-v3` (~3 GB) — best accuracy, heavy
- `large-v3-turbo` (1.6 GB) — recommended default

## Troubleshooting

Detailed recovery steps are in `references/troubleshooting.md`. Read it when the user reports:
- `whisper-cli failed: segmentation fault` — Homebrew ggml ABI mismatch
- `config not found: run hyprvoice onboarding` — onboarding didn't save
- Hotkey does nothing (no error, no text) — ydotool service stopped or Hyprland config didn't reload
- `pw-record not found` — pipewire-tools missing
- Compile fails on `libggml-git` — system needs `pacman -Syu` first

## Sharing this with friends

This skill lives at `~/.claude/skills/hyprvoice-install/`. To share it with a friend, either:
- Package it as a `.skill` file: `python -m skill_creator.scripts.package_skill ~/.claude/skills/hyprvoice-install` (requires the skill-creator skill installed), or
- Copy the whole directory into their `~/.claude/skills/`.
