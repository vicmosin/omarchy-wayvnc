#!/usr/bin/env bash
#
# WayVNC single-display setup for Omarchy (Hyprland, Lua config) + one MacBook Pro.
#
# Creates one virtual (headless) Hyprland output sized for the MacBook's screen and
# serves it over VNC on this machine's Tailscale address. The real monitor is not
# captured; `vnc-remote on` turns it off while you work remotely.
#
# Inspired by https://github.com/thariman/wayvnc-omarchy (MIT).
#
# Usage:
#   setup.sh --size 14|16 [--mac-ip 100.x.y.z] [--max-fps N]
#   setup.sh --uninstall [--mac-ip 100.x.y.z]
#
set -euo pipefail

# ---------------------------------------------------------------- settings ---

PORT=5900
SIZE=""
MAC_IP=""
MAX_FPS=60
UNINSTALL=false

WAYVNC_DIR="$HOME/.config/wayvnc"
WAYVNC_CONFIG="$WAYVNC_DIR/config"
START_SCRIPT="$HOME/.local/bin/omarchy-wayvnc-start"
REMOTE_SCRIPT="$HOME/.local/bin/vnc-remote"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_FILE="$UNIT_DIR/wayvnc.service"
MONITORS_LUA="$HOME/.config/hypr/monitors.lua"
MARK_BEGIN="-- >>> omarchy-wayvnc >>>"
MARK_END="-- <<< omarchy-wayvnc <<<"

# ------------------------------------------------------------------ output ---

c_red=$'\033[0;31m'; c_grn=$'\033[0;32m'; c_yel=$'\033[1;33m'; c_blu=$'\033[0;34m'; c_off=$'\033[0m'
step() { echo; echo "${c_blu}==> $*${c_off}"; }
ok()   { echo "${c_grn}  ✓ $*${c_off}"; }
warn() { echo "${c_yel}  ! $*${c_off}"; }
die()  { echo "${c_red}  ✗ $*${c_off}" >&2; exit 1; }

usage() { sed -n '11,13p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

# ------------------------------------------------------------------- args ---

while [[ $# -gt 0 ]]; do
  case "$1" in
    --size)      SIZE="${2:-}"; shift 2 ;;
    --mac-ip)    MAC_IP="${2:-}"; shift 2 ;;
    --max-fps)   MAX_FPS="${2:-}"; shift 2 ;;
    --uninstall) UNINSTALL=true; shift ;;
    -h|--help)   usage 0 ;;
    *)           echo "Unknown option: $1" >&2; usage 1 ;;
  esac
done

# MacBook Pro panel area *below the notch* (what a full-screen VNC window gets),
# in physical pixels. Rendered at scale 2 => crisp Retina text.
case "$SIZE" in
  14) MODE="3024x1890@60" ;;
  16) MODE="3456x2160@60" ;;
  "") $UNINSTALL || die "--size 14 or --size 16 is required" ;;
  *)  die "--size must be 14 or 16" ;;
esac

if [[ -n "$MAC_IP" && ! "$MAC_IP" =~ ^100\.([0-9]{1,3}\.){2}[0-9]{1,3}$ ]]; then
  die "--mac-ip must be the Mac's Tailscale IPv4 (run 'tailscale ip -4' on the Mac)"
fi
[[ "$MAX_FPS" =~ ^[0-9]+$ ]] || die "--max-fps must be a number"

# ----------------------------------------------------------------- helpers ---

ufw_active() { command -v ufw >/dev/null && sudo ufw status 2>/dev/null | grep -q '^Status: active'; }

remove_lua_block() {
  [[ -f "$MONITORS_LUA" ]] || return 0
  if grep -qF "$MARK_BEGIN" "$MONITORS_LUA"; then
    cp "$MONITORS_LUA" "$MONITORS_LUA.bak.$(date +%s)"
    sed -i "\|^$MARK_BEGIN\$|,\|^$MARK_END\$|d" "$MONITORS_LUA"
  fi
}

validate_hypr() {
  pgrep -x Hyprland >/dev/null || return 0
  hyprctl reload config-only >/dev/null
  local errs
  errs="$(hyprctl configerrors 2>/dev/null | grep -v '^\s*$' || true)"
  if [[ -n "$errs" ]]; then
    echo "$errs"
    die "Hyprland reports config errors (see above). Your monitors.lua backup is next to it."
  fi
  ok "Hyprland config reloaded without errors"
}

# --------------------------------------------------------------- uninstall ---

if $UNINSTALL; then
  step "Removing WayVNC MacBook setup"
  systemctl --user disable --now wayvnc.service 2>/dev/null || true
  rm -f "$UNIT_FILE" "$START_SCRIPT" "$REMOTE_SCRIPT"
  systemctl --user daemon-reload
  ok "Service and helper scripts removed (kept $WAYVNC_CONFIG)"

  remove_lua_block
  validate_hypr
  if pgrep -x Hyprland >/dev/null; then
    for out in $(hyprctl monitors all -j | jq -r '.[] | select(.name | startswith("HEADLESS-")) | .name'); do
      hyprctl output remove "$out" >/dev/null && ok "Removed virtual output $out"
    done
    hyprctl reload >/dev/null   # bring real monitors back if they were disabled
  fi

  if [[ -n "$MAC_IP" ]] && ufw_active; then
    sudo ufw delete allow in on tailscale0 proto tcp from "$MAC_IP" to any port "$PORT" >/dev/null 2>&1 || true
    sudo ufw delete deny in proto tcp to any port "$PORT" >/dev/null 2>&1 || true
    ok "Firewall rules for port $PORT removed"
  fi
  echo; ok "Done"
  exit 0
fi

# ------------------------------------------------------------------ checks ---

step "Checking system"
command -v pacman  >/dev/null || die "Needs an Arch-based system (pacman)"
command -v hyprctl >/dev/null || die "Hyprland is not installed"
command -v jq      >/dev/null || die "jq is required (omarchy pkg add jq)"
command -v tailscale >/dev/null || die "Tailscale is not installed"
[[ -f "$MONITORS_LUA" ]] || die "$MONITORS_LUA not found; this script targets Omarchy's Lua Hyprland config"

TS_IP="$(tailscale ip -4 2>/dev/null | head -1 || true)"
[[ -n "$TS_IP" ]] || die "No Tailscale IPv4 address. Is Tailscale up?"
ok "Tailscale IP: $TS_IP"
pgrep -x Hyprland >/dev/null && ok "Hyprland is running" || warn "Hyprland is not running; services start at next login"

# ----------------------------------------------------------------- install ---

step "Installing WayVNC"
if pacman -Q wayvnc >/dev/null 2>&1; then
  ok "wayvnc already installed"
else
  sudo pacman -S --needed --noconfirm wayvnc
  ok "wayvnc installed"
fi

# The original dual-display repo installs a second service; it conflicts with this one.
if systemctl --user list-unit-files wayvnc-headless.service >/dev/null 2>&1 \
   && [[ -f "$UNIT_DIR/wayvnc-headless.service" ]]; then
  step "Removing the old dual-display headless service"
  systemctl --user disable --now wayvnc-headless.service 2>/dev/null || true
  rm -f "$UNIT_DIR/wayvnc-headless.service" "$HOME/.local/bin/wayvnc-headless-setup.sh"
  rm -f "$WAYVNC_DIR/config-headless"
  ok "Old wayvnc-headless service removed"
fi

# ----------------------------------------------------------- wayvnc config ---

step "Writing WayVNC config"
mkdir -p "$WAYVNC_DIR" "$UNIT_DIR" "$HOME/.local/bin"
cat > "$WAYVNC_CONFIG" <<EOF
# Managed by setup.sh
# Listens only on the Tailscale address. No VNC password: access is limited by
# Tailscale (and, if configured, a ufw rule allowing only the MacBook).
address=$TS_IP
port=$PORT
enable_auth=false

xkb_layout=us
xkb_rules=evdev
EOF
chmod 600 "$WAYVNC_CONFIG"
ok "$WAYVNC_CONFIG"

# ------------------------------------------------------ Hyprland monitor rule ---

step "Adding the MacBook screen mode to monitors.lua"
remove_lua_block
cp "$MONITORS_LUA" "$MONITORS_LUA.bak.$(date +%s)"
cat >> "$MONITORS_LUA" <<EOF

$MARK_BEGIN
-- Virtual screen for VNC from a ${SIZE}" MacBook Pro (managed by setup.sh).
-- Hyprland numbers headless outputs per session, so cover the first few names.
for i = 1, 9 do
  hl.monitor({ output = "HEADLESS-" .. i, mode = "$MODE", position = "auto", scale = 2 })
end
$MARK_END
EOF
ok "Rule added for HEADLESS-* at $MODE, scale 2"
validate_hypr

# ------------------------------------------------------------ start script ---

step "Writing start script"
cat > "$START_SCRIPT" <<EOF
#!/usr/bin/env bash
# Managed by setup.sh
# Reuses an existing headless output (so service restarts don't pile up outputs),
# otherwise creates one, then serves it with wayvnc.
set -euo pipefail

MODE="$MODE"
MAX_FPS="$MAX_FPS"
CONFIG="$WAYVNC_CONFIG"
EOF
cat >> "$START_SCRIPT" <<'EOF'

headless() { hyprctl monitors all -j | jq -r '.[] | select(.name | startswith("HEADLESS-")) | .name'; }

# Wait for Hyprland's IPC.
for _ in $(seq 1 30); do hyprctl monitors -j >/dev/null 2>&1 && break; sleep 1; done
hyprctl monitors -j >/dev/null 2>&1 || { echo "Hyprland IPC not available" >&2; exit 1; }

OUT="$(headless | head -1)"
if [[ -z "$OUT" ]]; then
  hyprctl output create headless >/dev/null
  for _ in $(seq 1 20); do OUT="$(headless | head -1)"; [[ -n "$OUT" ]] && break; sleep 0.25; done
  [[ -n "$OUT" ]] || { echo "Failed to create headless output" >&2; exit 1; }
fi

# monitors.lua already covers HEADLESS-*; apply explicitly too in case it was edited.
hyprctl eval "hl.monitor({ output = \"$OUT\", mode = \"$MODE\", position = \"auto\", scale = 2 })" >/dev/null || true

echo "Serving $OUT ($MODE, scale 2)"
exec wayvnc --config="$CONFIG" --output="$OUT" --max-fps="$MAX_FPS"
EOF
chmod +x "$START_SCRIPT"
ok "$START_SCRIPT"

# ------------------------------------------------------ remote-mode toggle ---

step "Writing vnc-remote helper"
cat > "$REMOTE_SCRIPT" <<EOF
#!/usr/bin/env bash
# Managed by setup.sh
# vnc-remote on      turn off the real monitor(s); everything moves to the VNC screen
# vnc-remote off     turn the real monitor(s) back on (reloads Hyprland config)
# vnc-remote status  show service and monitor state
set -euo pipefail
PORT=$PORT
EOF
cat >> "$REMOTE_SCRIPT" <<'EOF'

physical() { hyprctl monitors -j | jq -r '.[] | select((.name | startswith("HEADLESS-")) or .name == "FALLBACK" | not) | .name'; }

case "${1:-status}" in
  on)
    systemctl --user is-active --quiet wayvnc.service \
      || { echo "wayvnc.service is not running; refusing to turn off the real monitor." >&2; exit 1; }
    ss -tln | grep -q ":$PORT " \
      || { echo "Nothing is listening on port $PORT; refusing to turn off the real monitor." >&2; exit 1; }
    for m in $(physical); do
      hyprctl eval "hl.monitor({ output = \"$m\", disabled = true })" >/dev/null && echo "Disabled $m"
    done
    ;;
  off)
    hyprctl reload >/dev/null && echo "Real monitor(s) restored"
    ;;
  status)
    systemctl --user --no-pager --lines=0 status wayvnc.service || true
    echo
    hyprctl monitors all -j | jq -r '.[] | "\(.name)\t\(.width)x\(.height)@\(.scale)\tdisabled=\(.disabled)"'
    ;;
  *) echo "Usage: vnc-remote on|off|status" >&2; exit 1 ;;
esac
EOF
chmod +x "$REMOTE_SCRIPT"
ok "$REMOTE_SCRIPT"

# --------------------------------------------------------- systemd service ---

step "Writing systemd user service"
cat > "$UNIT_FILE" <<'EOF'
# Managed by setup.sh
[Unit]
Description=WayVNC virtual screen for MacBook
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=%h/.local/bin/omarchy-wayvnc-start
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOF
systemctl --user daemon-reload
systemctl --user enable wayvnc.service >/dev/null 2>&1
ok "$UNIT_FILE (enabled)"

# ---------------------------------------------------------------- firewall ---

if [[ -n "$MAC_IP" ]]; then
  step "Restricting port $PORT to the MacBook ($MAC_IP)"
  if ufw_active; then
    if sudo ufw status | grep -q "$PORT/tcp.*ALLOW IN.*$MAC_IP"; then
      ok "Rule already present"
    else
      # ufw is first-match: put allow (Mac) then deny (everyone else) at the top.
      if sudo ufw status numbered | grep -q '^\['; then
        sudo ufw insert 1 deny in proto tcp to any port "$PORT" >/dev/null
        sudo ufw insert 1 allow in on tailscale0 proto tcp from "$MAC_IP" to any port "$PORT" >/dev/null
      else
        sudo ufw allow in on tailscale0 proto tcp from "$MAC_IP" to any port "$PORT" >/dev/null
        sudo ufw deny in proto tcp to any port "$PORT" >/dev/null
      fi
      ok "Only $MAC_IP may connect to port $PORT"
    fi
  else
    warn "ufw is not active; skipped. Access is limited by Tailscale only."
  fi
fi

# ------------------------------------------------------------ start/verify ---

if pgrep -x Hyprland >/dev/null; then
  step "Starting"
  systemctl --user restart wayvnc.service
  for _ in $(seq 1 10); do ss -tln | grep -q "$TS_IP:$PORT " && break; sleep 1; done
  if ss -tln | grep -q "$TS_IP:$PORT "; then
    ok "Listening on $TS_IP:$PORT"
  else
    warn "Not listening yet. Check: journalctl --user -u wayvnc.service -e"
  fi
fi

cat <<EOF

${c_grn}Done.${c_off}

  Connect from the Mac:   vnc://$TS_IP:$PORT   (full-screen the viewer window)
  Going remote:           vnc-remote on        (turns the real monitor off)
  Back at the desk:       vnc-remote off
  Status / logs:          vnc-remote status  |  journalctl --user -u wayvnc.service -f
  Uninstall:              $0 --uninstall${MAC_IP:+ --mac-ip $MAC_IP}

  Make sure you can SSH in (e.g. 'sudo tailscale set --ssh') before using
  'vnc-remote on': if VNC breaks, 'ssh <this-host> vnc-remote off' recovers.
EOF
