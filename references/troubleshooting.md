# Hyprvoice troubleshooting

The issues you are most likely to hit, in order of likelihood. Each has the symptom, the root cause, and the exact fix.

## 0. Long sentences get typed twice (the duplication bug)

**Symptom:** You speak one sentence, but for long transcriptions (~150+ characters) the text shows up twice. Short transcriptions appear once and work normally. Looking carefully, the first paste is often **truncated** mid-word and the full text follows immediately after.

**Cause:** The default `[injection]` backend order is `["ydotool", "wtype", "clipboard"]`. `ydotool` types one keystroke at a time via the kernel's `uinput` interface — at ~30-50 chars/sec it is **too slow** to finish long transcriptions within its 5-second timeout. The daemon kills it mid-paste and falls back to `wtype` (which uses Wayland's instant virtual-keyboard protocol). `wtype` then types the full text. The user sees both attempts: the partial ydotool output + the complete wtype output.

**Diagnose:**

```bash
journalctl --user -u hyprvoice --since "10 minutes ago" --no-pager | grep -E "Injection|failed"
```

If you see `Injection: ydotool failed: signal: killed, trying next backend` followed by `Injection: success via wtype`, you have this bug.

**Fix:** Put `wtype` first in the backend list. `wtype` is instant for any length, so the fallback path never triggers.

```bash
sed -i 's/backends = \["ydotool", "wtype", "clipboard"\]/backends = ["wtype", "ydotool", "clipboard"]/' ~/.config/hyprvoice/config.toml
```

The daemon hot-reloads the config — no restart needed. Test with a long sentence; it should appear once, instantly.

**Why not just remove `ydotool`?** `wtype` does not work in Xwayland windows (Slack desktop, many Electron apps). Keeping `ydotool` as a fallback preserves dictation in those apps. Long-text duplication only happens when `ydotool` is the **primary** — as a fallback, it only runs when `wtype` fails, which is normally in Xwayland-only apps where you'd rarely paste 200-char essays anyway.

## 1. `whisper-cli failed: signal: segmentation fault (core dumped)`

**Symptom:** A `Hyprvoice Error` notification appears the first time you try to dictate, saying transcription failed with a segfault.

**Cause:** ABI mismatch between two `libggml.so` versions. The `whisper.cpp` AUR package is built against Arch's `libggml-git` (e.g. 0.12.0), but if Homebrew is installed and has an *older* `ggml` formula (e.g. 0.9.8), Homebrew's library directory ends up in the binary's RUNPATH and gets loaded first. The Vulkan/CPU backend objects come from one version, the base library from the other, and they crash.

**Diagnose:**

```bash
readelf -d "$(command -v whisper-cli)" | grep RUNPATH
ldd "$(command -v whisper-cli)" | grep ggml
brew list --versions ggml 2>/dev/null
```

If RUNPATH contains `/home/linuxbrew/.linuxbrew/lib` and `brew list --versions ggml` shows a version below what Arch is shipping, you have this bug.

**Fix:**

```bash
brew upgrade ggml
```

This bumps Homebrew's ggml to its latest stable (which usually matches Arch's). After upgrading, retry the push-to-talk — no service restart needed.

**Cleaner long-term fix (only if upgrade doesn't work):** rebuild the AUR package with a Homebrew-free PATH so the binary's RUNPATH points only at `/usr/lib`:

```bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin yay -S --rebuild whisper.cpp
```

## 2. `config not found: run hyprvoice onboarding`

**Symptom:** `hyprvoice.service` starts then dies immediately. `journalctl --user -u hyprvoice` shows `Config: failed to load initial configuration: config not found`.

**Cause:** The user ran `hyprvoice onboarding` but did not reach the "Save & Exit" menu — they pressed Esc or Ctrl-C, or closed the terminal partway through. No `config.toml` was written.

**Fix:**

```bash
ls ~/.config/hyprvoice/config.toml || hyprvoice onboarding
```

In the wizard, navigate **all the way** to the final summary screen and select **Save & Exit**. Then:

```bash
systemctl --user restart hyprvoice.service
systemctl --user is-active hyprvoice.service  # should print: active
```

## 3. Hotkey does nothing — no error, no text

**Symptom:** Pressing the hotkey does nothing. No notification. No text typed.

**Cause:** One of three things, in this order of likelihood:

1. `ydotool.service` (the user systemd unit) is not running, so text injection has no backend.
2. The Hyprland config didn't reload, so the keybind isn't active.
3. The hotkey conflicts with an existing binding.

**Diagnose & fix:**

```bash
# (a) Is ydotool running?
systemctl --user is-active ydotool.service
# If inactive:
systemctl --user enable --now ydotool.service

# (b) Did Hyprland pick up the keybind?
hyprctl binds | grep -i hyprvoice
# Empty? Then reload:
hyprctl reload

# (c) Conflict check — search bindings for the key
grep -E 'SUPER.*R\b' ~/.config/hypr/bindings.conf
```

If you see multiple bindings for the same key, the earlier one wins. Either remove the conflict or change the hyprvoice key in `bindings.conf`.

## 4. `pw-record not found` in journalctl

**Symptom:** Daemon logs say `pw-record not found: %w (install pipewire-tools)`.

**Cause:** PipeWire CLI tools missing. On most Arch installs `pw-record` ships inside the `pipewire` package itself, but minimal setups may have stripped it.

**Fix:**

```bash
sudo pacman -S --needed pipewire
```

## 5. `whisper.cpp` AUR build fails on `libggml-git`

**Symptom:** `yay -S whisper.cpp` errors with something like:

```
error: failed retrieving file 'openblas-0.3.32-1-x86_64.pkg.tar.zst' from stable-mirror.omarchy.org : The requested URL returned error: 404
```

**Cause:** Omarchy's pinned mirror has a stale package database — references an `openblas` version no longer published.

**Fix:**

```bash
sudo pacman -Syy        # refresh mirror metadata
# If that's not enough:
sudo pacman -Syu        # full system upgrade (recommended; Arch doesn't support partial upgrades)
# Then retry:
yay -S --noconfirm whisper.cpp hyprvoice-bin
```

## 6. Build runs forever — is it stuck?

**Symptom:** During `yay -S whisper.cpp` you see endless output like `MUL_MAT(type_a=q6_K,type_b=f32,m=16,n=2,k=256,...): OK` scrolling by for many minutes.

**Cause:** It's not stuck. That's `whisper.cpp`'s post-build `test-backend-ops` test suite, which validates matrix multiplication across every quantization × backend combination. On a typical laptop CPU it takes 5-15 minutes. The actual compile/link is fast; the tests are what's slow.

**Fix:** Wait. Don't kill it.

## 7. sudo timed out reading password

**Symptom:** Build finishes after a long compile, then yay fails with `sudo: timed out reading password` when trying to install the package.

**Cause:** The compile took longer than sudo's password cache (default ~5 min), and yay re-prompted while you weren't looking.

**Fix:** Just re-run the same `yay -S` command. The compiled `.pkg.tar.zst` is cached under `~/.cache/yay/` and yay will reuse it — no recompile. Use `sudo -v` first to refresh the cache.

```bash
sudo -v && yay -S --noconfirm whisper.cpp hyprvoice-bin
```

The installer script in this skill handles this by keeping a background sudo refresh loop running.
