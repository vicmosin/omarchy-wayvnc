#!/usr/bin/env bash
#
# WayVNC setup for Omarchy (Hyprland, Lua config): private remote desktop from a MacBook
# over Tailscale.
#
# When the Mac connects, a virtual screen sized for the MacBook takes over: the real
# monitor and the local keyboard/mouse are turned off, so nobody at the machine can watch
# or interfere. When the Mac disconnects, the screen locks and the monitor and inputs come
# back. Nothing to run by hand.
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
BIN_DIR="$HOME/.local/bin"
START_SCRIPT="$BIN_DIR/omarchy-wayvnc-start"
REMOTE_SCRIPT="$BIN_DIR/vnc-remote"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_WAYVNC="$UNIT_DIR/wayvnc.service"
UNIT_REMOTE="$UNIT_DIR/vnc-remote.service"
MONITORS_LUA="$HOME/.config/hypr/monitors.lua"
MARK_BEGIN="-- >>> omarchy-wayvnc >>>"
MARK_END="-- <<< omarchy-wayvnc <<<"

# ------------------------------------------------------------------ output ---

c_red=$'\033[0;31m'; c_grn=$'\033[0;32m'; c_yel=$'\033[1;33m'; c_blu=$'\033[0;34m'; c_off=$'\033[0m'
step() { echo; echo "${c_blu}==> $*${c_off}"; }
ok()   { echo "${c_grn}  ✓ $*${c_off}"; }
warn() { echo "${c_yel}  ! $*${c_off}"; }
die()  { echo "${c_red}  ✗ $*${c_off}" >&2; exit 1; }

usage() { sed -n '14,15p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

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
  if grep -qF -- "$MARK_BEGIN" "$MONITORS_LUA"; then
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

# Bring back real monitors and inputs, drop virtual outputs.
restore_desktop() {
  pgrep -x Hyprland >/dev/null || return 0
  hyprctl reload >/dev/null
  if hyprctl monitors -j | jq -e 'any(.[]; .name != "FALLBACK" and (.name | startswith("HEADLESS-") | not))' >/dev/null; then
    for out in $(hyprctl monitors all -j | jq -r '.[] | select(.name | startswith("HEADLESS-")) | .name'); do
      hyprctl output remove "$out" >/dev/null && ok "Removed virtual output $out"
    done
  fi
}

# --------------------------------------------------------------- uninstall ---

if $UNINSTALL; then
  step "Removing WayVNC setup"
  systemctl --user disable --now vnc-remote.service wayvnc.service 2>/dev/null || true
  rm -f "$UNIT_WAYVNC" "$UNIT_REMOTE" "$START_SCRIPT" "$REMOTE_SCRIPT"
  rm -f "${XDG_RUNTIME_DIR:-/tmp}/omarchy-wayvnc.remote"
  systemctl --user daemon-reload
  ok "Services and scripts removed (kept $WAYVNC_CONFIG)"

  remove_lua_block
  validate_hypr
  restore_desktop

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
command -v pacman    >/dev/null || die "Needs an Arch-based system (pacman)"
command -v hyprctl   >/dev/null || die "Hyprland is not installed"
command -v jq        >/dev/null || die "jq is required (omarchy pkg add jq)"
command -v socat     >/dev/null || die "socat is required (omarchy pkg add socat)"
command -v tailscale >/dev/null || die "Tailscale is not installed"
command -v omarchy-system-lock >/dev/null || die "omarchy-system-lock not found; this script targets Omarchy"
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
if [[ -f "$UNIT_DIR/wayvnc-headless.service" ]]; then
  step "Removing the old dual-display headless service"
  systemctl --user disable --now wayvnc-headless.service 2>/dev/null || true
  rm -f "$UNIT_DIR/wayvnc-headless.service" "$BIN_DIR/wayvnc-headless-setup.sh" "$WAYVNC_DIR/config-headless"
  ok "Old wayvnc-headless service removed"
fi

# ----------------------------------------------------------- wayvnc config ---

step "Writing WayVNC config"
mkdir -p "$WAYVNC_DIR" "$UNIT_DIR" "$BIN_DIR"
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
-- Only exists while the Mac is connected. Hyprland numbers headless outputs per
-- session, so cover the first few names.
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
# Starts wayvnc on the real monitor. vnc-remote switches it to a virtual screen when
# the Mac connects. If no real monitor is present, starts on a virtual screen instead.
set -euo pipefail

MODE="$MODE"
MAX_FPS="$MAX_FPS"
CONFIG="$WAYVNC_CONFIG"
EOF
cat >> "$START_SCRIPT" <<'EOF'

real()     { hyprctl monitors -j | jq -r '.[] | select(.name != "FALLBACK" and (.name | startswith("HEADLESS-") | not)) | .name'; }
headless() { hyprctl monitors all -j | jq -r '.[] | select(.name | startswith("HEADLESS-")) | .name'; }

for _ in $(seq 1 30); do hyprctl monitors -j >/dev/null 2>&1 && break; sleep 1; done
hyprctl monitors -j >/dev/null 2>&1 || { echo "Hyprland IPC not available" >&2; exit 1; }

OUT="$(headless | head -1)"
[[ -n "$OUT" ]] || OUT="$(real | head -1)"
if [[ -z "$OUT" ]]; then
  hyprctl output create headless >/dev/null
  for _ in $(seq 1 20); do OUT="$(headless | head -1)"; [[ -n "$OUT" ]] && break; sleep 0.25; done
  [[ -n "$OUT" ]] || { echo "Failed to create a virtual output" >&2; exit 1; }
  hyprctl eval "hl.monitor({ output = \"$OUT\", mode = \"$MODE\", position = \"auto\", scale = 2 })" >/dev/null || true
fi

echo "Serving $OUT"
exec wayvnc --config="$CONFIG" --output="$OUT" --max-fps="$MAX_FPS"
EOF
chmod +x "$START_SCRIPT"
ok "$START_SCRIPT"

# ------------------------------------------------------- privacy switcher ---

step "Writing vnc-remote (switches automatically on connect/disconnect)"
cat > "$REMOTE_SCRIPT" <<EOF
#!/usr/bin/env bash
# Managed by setup.sh
#
# vnc-remote watch    run by vnc-remote.service; reacts to VNC connects/disconnects
# vnc-remote on       remote mode by hand: virtual screen, real monitor + local input off
# vnc-remote off      back to normal by hand: lock, real monitor + local input on
# vnc-remote status   show state
#
# Recovery from another machine: ssh <host> vnc-remote off
set -euo pipefail

MODE="$MODE"
EOF
cat >> "$REMOTE_SCRIPT" <<'EOF'

# Over SSH there is no desktop session environment: find it, so hyprctl, wayvncctl,
# systemctl --user and the lock command reach the running desktop.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
while IFS= read -r line; do
  case "$line" in
    HYPRLAND_INSTANCE_SIGNATURE=*|WAYLAND_DISPLAY=*|DBUS_SESSION_BUS_ADDRESS=*|PATH=*)
      name="${line%%=*}"
      # PATH: always take the session's (it has Omarchy's commands); others only if unset.
      if [[ "$name" == PATH || -z "${!name:-}" ]]; then export "$line"; fi ;;
  esac
done < <(systemctl --user show-environment 2>/dev/null || true)
if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  HYPRLAND_INSTANCE_SIGNATURE="$(ls -t "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -1)"
  export HYPRLAND_INSTANCE_SIGNATURE
fi

STATE="$XDG_RUNTIME_DIR/omarchy-wayvnc.remote"
LOCK="$XDG_RUNTIME_DIR/omarchy-wayvnc.lock"

log()      { echo "vnc-remote: $*"; }
real()     { hyprctl monitors all -j | jq -r '.[] | select(.name != "FALLBACK" and (.name | startswith("HEADLESS-") | not)) | .name'; }
real_on()  { hyprctl monitors -j | jq -r '.[] | select(.name != "FALLBACK" and (.name | startswith("HEADLESS-") | not)) | .name'; }
headless() { hyprctl monitors all -j | jq -r '.[] | select(.name | startswith("HEADLESS-")) | .name'; }
clients()  { wayvncctl -j client-list 2>/dev/null | jq 'length' 2>/dev/null || echo 0; }

# Local keyboards, mice, touchpads etc. Virtual devices (VNC input, input methods) are kept.
physical_inputs() {
  hyprctl devices -j | jq -r '
    [.keyboards[]?, .mice[]?, .tablets[]?, .touch[]?, .switches[]?]
    | .[].name | select(test("virtual"; "i") | not)' | sort -u
}

set_input() {  # name, true|false
  local name="$1"
  [[ "$name" == *[[:cntrl:]]* ]] && return 0
  name=${name//\\/\\\\}; name=${name//\"/\\\"}
  hyprctl eval "hl.device({ name = \"$name\", enabled = $2 })" >/dev/null || true
}

# Hide the real monitor and local input. Safe to call repeatedly.
privacy_apply() {
  local out m d
  out="$(headless | head -1)"
  if [[ -z "$out" ]]; then
    hyprctl output create headless >/dev/null
    for _ in $(seq 1 20); do out="$(headless | head -1)"; [[ -n "$out" ]] && break; sleep 0.25; done
    [[ -n "$out" ]] || { log "failed to create a virtual output"; return 1; }
  fi
  hyprctl eval "hl.monitor({ output = \"$out\", mode = \"$MODE\", position = \"auto\", scale = 2 })" >/dev/null || true
  # Switch the VNC picture first, so wayvnc never loses its output.
  wayvncctl output-set "$out" >/dev/null 2>&1 || true
  for m in $(real_on); do
    hyprctl eval "hl.monitor({ output = \"$m\", disabled = true })" >/dev/null && log "disabled monitor $m"
  done
  while IFS= read -r d; do
    [[ -n "$d" ]] && set_input "$d" false
  done < <(physical_inputs)
  log "local input disabled"
}

remote_on() {
  touch "$STATE"
  privacy_apply
  log "remote mode on"
}

remote_off() {  # [force]
  [[ -f "$STATE" || "${1:-}" == force ]] || return 0
  # Lock before anything shows up on the real monitor again.
  omarchy-system-lock >/dev/null 2>&1 || loginctl lock-session || true
  sleep 1
  rm -f "$STATE"            # before reload, so the reload watcher doesn't re-apply
  hyprctl reload >/dev/null # restores monitors and input devices from config
  local m=""
  for _ in $(seq 1 20); do m="$(real_on | head -1)"; [[ -n "$m" ]] && break; sleep 0.25; done
  if [[ -n "$m" ]]; then
    wayvncctl output-set "$m" >/dev/null 2>&1 || true
    for out in $(headless); do hyprctl output remove "$out" >/dev/null && log "removed $out"; done
  else
    log "no real monitor connected; keeping the virtual screen"
  fi
  log "remote mode off (locked)"
}

locked() { flock "$LOCK" "$0" "$@"; }

# Make the state match reality (used at startup and after wayvnc restarts).
sync() {
  if (( $(clients) > 0 )); then remote_on; else remote_off; fi
}

watch_hypr() {
  # Saving a Hyprland config file reloads it, which would bring the monitor and
  # local input back. Re-apply privacy while the Mac is connected.
  local sock="$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock"
  while true; do
    socat -U - "UNIX-CONNECT:$sock" 2>/dev/null | while IFS= read -r ev; do
      case "$ev" in
        configreloaded*|monitoradded*) [[ -f "$STATE" ]] && locked _reapply ;;
      esac
    done
    sleep 2
  done
}

watch() {
  watch_hypr &
  trap 'kill 0' EXIT
  wayvncctl -j -w -r event-receive | while IFS= read -r ev; do
    case "$(jq -r '.method' <<<"$ev" 2>/dev/null)" in
      client-connected)    log "client connected"; locked _on ;;
      client-disconnected) (( $(jq -r '.params.connection_count // 0' <<<"$ev") == 0 )) && { log "last client left"; locked _off; } ;;
      wayvnc-startup)      locked _sync ;;
      wayvnc-shutdown)     log "wayvnc stopped"; locked _off ;;
    esac
  done
}

case "${1:-status}" in
  watch)    watch ;;
  on)       locked _on ;;
  off)
    # Recovery: end any VNC session and restore the desktop, whatever the state file says.
    for id in $(wayvncctl -j client-list 2>/dev/null | jq -r '.[].id' 2>/dev/null); do
      wayvncctl client-disconnect "$id" >/dev/null 2>&1 && echo "Disconnected VNC client $id"
    done
    locked _forceoff
    echo "Desktop restored (locked)"
    ;;
  _on)      remote_on ;;
  _off)     remote_off ;;
  _forceoff) remote_off force ;;
  _sync)    sync ;;
  _reapply) [[ -f "$STATE" ]] && { sleep 0.5; privacy_apply; } ;;
  status)
    [[ -f "$STATE" ]] && echo "remote mode: ON" || echo "remote mode: off"
    echo "VNC clients: $(clients)"
    systemctl --user is-active wayvnc.service vnc-remote.service | paste -sd' ' | sed 's/^/services (wayvnc, vnc-remote): /'
    hyprctl monitors all -j | jq -r '.[] | "\(.name)\t\(.width)x\(.height)@\(.scale)\tdisabled=\(.disabled)"'
    ;;
  *) echo "Usage: vnc-remote status|on|off" >&2; exit 1 ;;
esac
EOF
chmod +x "$REMOTE_SCRIPT"
ok "$REMOTE_SCRIPT"

# -------------------------------------------------------- systemd services ---

step "Writing systemd user services"
cat > "$UNIT_WAYVNC" <<'EOF'
# Managed by setup.sh
[Unit]
Description=WayVNC remote desktop
After=graphical-session.target
PartOf=graphical-session.target
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=%h/.local/bin/omarchy-wayvnc-start
# Restart even on a clean exit: wayvnc quits when its output disappears.
Restart=always
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOF
cat > "$UNIT_REMOTE" <<'EOF'
# Managed by setup.sh
[Unit]
Description=Hide the real monitor and local input while a VNC client is connected
After=graphical-session.target wayvnc.service
PartOf=graphical-session.target
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=%h/.local/bin/vnc-remote watch
Restart=always
RestartSec=2

[Install]
WantedBy=graphical-session.target
EOF
systemctl --user daemon-reload
systemctl --user enable wayvnc.service vnc-remote.service >/dev/null 2>&1
ok "wayvnc.service and vnc-remote.service (enabled)"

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
  # Start clean: no leftover virtual screen from an earlier setup, real monitor on.
  systemctl --user stop vnc-remote.service wayvnc.service 2>/dev/null || true
  rm -f "${XDG_RUNTIME_DIR:-/tmp}/omarchy-wayvnc.remote"
  restore_desktop
  systemctl --user start wayvnc.service
  for _ in $(seq 1 10); do ss -tln | grep -q "$TS_IP:$PORT " && break; sleep 1; done
  systemctl --user start vnc-remote.service
  if ss -tln | grep -q "$TS_IP:$PORT "; then
    ok "Listening on $TS_IP:$PORT"
  else
    warn "Not listening yet. Check: journalctl --user -u wayvnc.service -e"
  fi
fi

cat <<EOF

${c_grn}Done.${c_off}

  Connect from the Mac:   vnc://$TS_IP:$PORT   (full-screen the viewer window)
  While connected:        real monitor and local keyboard/mouse are off
  On disconnect:          screen locks, monitor and input come back
  Status / logs:          vnc-remote status  |  journalctl --user -u vnc-remote -u wayvnc -f
  Uninstall:              $0 --uninstall${MAC_IP:+ --mac-ip $MAC_IP}

  Set up SSH as a fallback ('sudo tailscale set --ssh'): if anything goes wrong
  while you're away, 'ssh <this-host> vnc-remote off' restores the desktop.
EOF
