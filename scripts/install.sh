#!/usr/bin/env bash
# Hyprvoice push-to-talk installer for Omarchy / Arch + Hyprland.
# Idempotent — safe to re-run.
#
# Overrides via env vars:
#   WHISPER_MODEL=base.en       (default: large-v3-turbo)
#   HYPR_KEY="SUPER, V"         (default: "SUPER, R")
#   HYPR_BINDINGS=/path/to/file (default: ~/.config/hypr/bindings.conf)
#
# Exit codes:
#   0   success
#   1   preflight failed (wrong distro, no Wayland, missing yay)
#   2   dependency install failed
#   3   model download failed
#   4   keybind / service setup failed

set -euo pipefail

WHISPER_MODEL="${WHISPER_MODEL:-large-v3-turbo}"
HYPR_KEY="${HYPR_KEY:-SUPER, R}"
HYPR_BINDINGS="${HYPR_BINDINGS:-$HOME/.config/hypr/bindings.conf}"

c_red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
c_green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
c_blue()  { printf '\033[0;34m%s\033[0m\n' "$*"; }
c_yel()   { printf '\033[0;33m%s\033[0m\n' "$*"; }
step()    { echo; c_blue "==> $*"; }

# ---------------------------------------------------------------------------
# Step 0 — Preflight
# ---------------------------------------------------------------------------
step "Preflight check"

if [ ! -f /etc/arch-release ]; then
  c_red "This script is Arch-only (/etc/arch-release not found)."
  c_red "For other distros, see https://github.com/leonardotrapani/hyprvoice"
  exit 1
fi
c_green "  Arch detected."

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
  c_red "No Wayland session detected (WAYLAND_DISPLAY is empty)."
  c_red "Hyprvoice needs Wayland — open a Hyprland session and re-run."
  exit 1
fi
c_green "  Wayland session active."

if command -v yay >/dev/null 2>&1; then
  AUR="yay"
elif command -v paru >/dev/null 2>&1; then
  AUR="paru"
else
  c_red "Neither yay nor paru found. Install one first:"
  c_red "  sudo pacman -S --needed base-devel git && git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si"
  exit 1
fi
c_green "  AUR helper: $AUR"

# ---------------------------------------------------------------------------
# Step 1 — Refresh pacman + cache sudo
# ---------------------------------------------------------------------------
step "Refreshing package databases (sudo required)"
c_yel "  Tip: stay at the keyboard for the next ~10 minutes — sudo may re-prompt during the long whisper.cpp compile."
sudo -v
sudo pacman -Syy --noconfirm

# Background keep-sudo-alive for the duration of this script.
( while true; do sudo -n true; sleep 60; kill -0 "$$" 2>/dev/null || exit; done ) 2>/dev/null &
SUDO_KEEPALIVE_PID=$!
trap 'kill $SUDO_KEEPALIVE_PID 2>/dev/null || true' EXIT

# ---------------------------------------------------------------------------
# Step 2 — Install official-repo deps (fast)
# ---------------------------------------------------------------------------
step "Installing official-repo dependencies"
sudo pacman -S --needed --noconfirm wl-clipboard pipewire ydotool

# ---------------------------------------------------------------------------
# Step 3 — Detect Homebrew ggml ABI conflict (the bug from our install)
# ---------------------------------------------------------------------------
step "Checking for Homebrew ggml ABI conflict"
if command -v brew >/dev/null 2>&1; then
  if brew list 2>/dev/null | grep -q '^ggml$'; then
    brew_ggml_ver=$(brew list --versions ggml | awk '{print $2}')
    c_yel "  Homebrew has ggml $brew_ggml_ver installed."
    c_yel "  Arch's whisper.cpp links against libggml-git (currently 0.12.x)."
    c_yel "  If versions diverge, whisper-cli will segfault at runtime."
    c_yel "  Upgrading Homebrew's ggml to latest stable to keep ABI in sync..."
    brew upgrade ggml || c_yel "  brew upgrade ggml returned non-zero — may already be latest."
  else
    c_green "  Homebrew installed but no ggml package — no conflict."
  fi
else
  c_green "  Homebrew not installed — no conflict possible."
fi

# ---------------------------------------------------------------------------
# Step 4 — Install AUR packages (slow — whisper.cpp compiles from source)
# ---------------------------------------------------------------------------
step "Installing AUR packages: whisper.cpp + hyprvoice-bin"
c_yel "  whisper.cpp compiles from source — this takes 5-15 min (test suite at the end is the longest part)."
c_yel "  Do not close this terminal."
$AUR -S --needed --noconfirm whisper.cpp hyprvoice-bin

# ---------------------------------------------------------------------------
# Step 5 — Verify binaries exist
# ---------------------------------------------------------------------------
step "Verifying installed binaries"
for bin in whisper-cli ydotool hyprvoice; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    c_red "  $bin not found on PATH after install — something went wrong."
    exit 2
  fi
  c_green "  $bin found: $(command -v $bin)"
done

# ---------------------------------------------------------------------------
# Step 6 — Download Whisper model
# ---------------------------------------------------------------------------
step "Downloading Whisper model: $WHISPER_MODEL"
model_file="$HOME/.local/share/hyprvoice/models/whisper/ggml-${WHISPER_MODEL}.bin"
if [ -f "$model_file" ]; then
  c_green "  Model already downloaded: $model_file"
else
  hyprvoice model download "$WHISPER_MODEL" || {
    c_red "  Model download failed."
    exit 3
  }
fi

# ---------------------------------------------------------------------------
# Step 7 — Add Hyprland keybind (idempotent)
# ---------------------------------------------------------------------------
step "Adding Hyprland push-to-talk keybind: $HYPR_KEY"
if [ ! -f "$HYPR_BINDINGS" ]; then
  c_red "  Hyprland bindings file not found: $HYPR_BINDINGS"
  c_red "  Is this really a Hyprland install? Set HYPR_BINDINGS to the right path and re-run."
  exit 4
fi

if grep -qE '^[[:space:]]*bind[[:space:]]*=[[:space:]]*'"$(printf %s "$HYPR_KEY" | sed 's/[].*[]/\\&/g')"',[[:space:]]*exec,[[:space:]]*hyprvoice toggle' "$HYPR_BINDINGS"; then
  c_green "  Keybind already present — skipping."
else
  cat >> "$HYPR_BINDINGS" <<EOF

# Hyprvoice push-to-talk: hold to record, release to transcribe (added by hyprvoice-install skill)
bind  = $HYPR_KEY, exec, hyprvoice toggle
bindr = $HYPR_KEY, exec, hyprvoice toggle
EOF
  c_green "  Keybind appended to $HYPR_BINDINGS"
fi

# ---------------------------------------------------------------------------
# Step 8 — Enable ydotool service (needed for Wayland text injection)
# ---------------------------------------------------------------------------
step "Enabling ydotool user service"
systemctl --user enable --now ydotool.service
sleep 1
if systemctl --user is-active ydotool.service >/dev/null; then
  c_green "  ydotool.service is active."
else
  c_red "  ydotool.service failed to start. Run 'systemctl --user status ydotool' to see why."
  exit 4
fi

# ---------------------------------------------------------------------------
# Step 9 — Reload Hyprland config
# ---------------------------------------------------------------------------
step "Reloading Hyprland config"
if command -v hyprctl >/dev/null 2>&1; then
  hyprctl reload >/dev/null && c_green "  Hyprland reloaded."
else
  c_yel "  hyprctl not found — log out and back in to apply the new keybind."
fi

# ---------------------------------------------------------------------------
# Step 10 — Patch injection backend order if onboarding already ran (idempotent)
#
# Why: the default backend order is ["ydotool", "wtype", "clipboard"]. ydotool
# types one keystroke at a time via uinput, which is slow — for long
# transcriptions (>~130 chars) it exceeds its 5s timeout. The daemon kills it
# mid-paste and falls back to wtype, which retypes the full text. The user sees
# duplicated output (partial first paste + full second paste).
#
# Fix: put wtype (instant Wayland virtual-keyboard protocol) first. ydotool
# remains as the Xwayland-compatible fallback for legacy apps.
# ---------------------------------------------------------------------------
CONFIG_TOML="$HOME/.config/hyprvoice/config.toml"
if [ -f "$CONFIG_TOML" ]; then
  step "Patching injection backend order in config.toml"
  if grep -qF 'backends = ["ydotool", "wtype", "clipboard"]' "$CONFIG_TOML"; then
    sed -i 's/backends = \["ydotool", "wtype", "clipboard"\]/backends = ["wtype", "ydotool", "clipboard"]/' "$CONFIG_TOML"
    c_green "  Reordered: backends = [\"wtype\", \"ydotool\", \"clipboard\"]"
    c_green "  Fixes long-text duplication caused by ydotool timeout + fallback to wtype."
  else
    c_green "  Backend order already non-default — leaving config untouched."
  fi
else
  c_yel "  config.toml does not exist yet — re-run this script ONCE after onboarding"
  c_yel "  to apply the long-text duplication fix (or apply manually, see ONE MORE STEP below)."
fi

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
echo
c_green "============================================================"
c_green "  Automated install complete."
c_green "============================================================"
echo
c_yel "ONE MORE STEP — interactive onboarding (cannot be automated):"
echo
echo "  1. Run:  hyprvoice onboarding"
echo "  2. Voice Model Provider  -> Whisper.cpp (local)"
echo "  3. Voice Model           -> $WHISPER_MODEL"
echo "  4. LLM post-processing   -> disabled (keep it lifetime-free)"
echo "  5. Final screen          -> 'Save & Exit'  (NOT Esc/Ctrl-C — that loses the config)"
echo
echo "Then apply the long-text-duplication fix (one-liner — or re-run this script):"
echo "  sed -i 's/backends = \\[\"ydotool\", \"wtype\", \"clipboard\"\\]/backends = [\"wtype\", \"ydotool\", \"clipboard\"]/' ~/.config/hyprvoice/config.toml"
echo
echo "Then enable the daemon:"
echo "  systemctl --user enable --now hyprvoice.service"
echo
echo "Test:"
echo "  Open any text field, hold $HYPR_KEY, speak a LONG sentence (50+ words),"
echo "  release. Text should appear ONCE, instantly. If it appears twice, the"
echo "  backend-order patch above didn't apply — re-run it manually."
echo
