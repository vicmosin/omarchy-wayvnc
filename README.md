# omarchy-wayvnc

Private remote desktop from one MacBook Pro to an [Omarchy](https://omarchy.org/) (Hyprland) machine over Tailscale.

[WayVNC](https://github.com/any1/wayvnc) listens on the machine's Tailscale address. When the
Mac connects, a **virtual screen** sized for the MacBook (scale 2, sharp on Retina) takes over,
and the real monitor and local keyboard/mouse are turned off, so nobody at the machine can watch
or interfere. When the Mac disconnects, the screen locks and the monitor and input come back.
Nothing to run by hand.

Inspired by [thariman/wayvnc-omarchy](https://github.com/thariman/wayvnc-omarchy) (MIT).

## Requirements

- Omarchy with Hyprland's Lua config (`~/.config/hypr/monitors.lua`)
- Tailscale up on both machines
- `jq` and `socat`; `wayvnc` is installed by the script
- A VNC viewer on the Mac that can scale to fit (macOS Screen Sharing, RealVNC Viewer)

## Install

```bash
# on the Mac: tailscale ip -4   -> e.g. 100.101.102.103
./setup.sh --size 14 --mac-ip 100.101.102.103   # or --size 16
```

| Flag | Meaning |
|------|---------|
| `--size 14\|16` | MacBook Pro model: 3024x1890 or 3456x2160 (panel area below the notch) |
| `--mac-ip IP` | Optional. Adds ufw rules so only this Tailscale IP can reach port 5900 |
| `--max-fps N` | Optional. Default 60 |
| `--uninstall` | Removes everything (pass `--mac-ip` again to remove the firewall rules) |

## Use

On the Mac, connect to `vnc://<tailscale-ip>:5900`, make the viewer full screen and turn on
**scale to fit**. The virtual screen has 2x Retina pixels; without scaling everything looks
twice as big.

| Event | What happens on the Omarchy machine |
|-------|-------------------------------------|
| Mac connects | virtual screen created, VNC switches to it, real monitor and local input off |
| Mac disconnects (last client) | screen locks, real monitor and local input back, virtual screen removed |
| WayVNC crashes or stops | same as disconnect |
| Hyprland config reloads while connected | monitor and input switched off again |

```bash
vnc-remote status   # state, clients, monitors
vnc-remote off      # recovery: drop VNC clients, lock, restore monitor and input
vnc-remote on       # remote mode by hand
```

## What it changes

- `~/.config/wayvnc/config`: bound to the Tailscale IP, port 5900, **no VNC password**
- `~/.config/hypr/monitors.lua`: a marked block with the mode rule for `HEADLESS-*` (a backup is made first)
- `~/.config/systemd/user/wayvnc.service` (`~/.local/bin/omarchy-wayvnc-start`)
- `~/.config/systemd/user/vnc-remote.service` (`~/.local/bin/vnc-remote watch`)
- ufw rules for port 5900 (only with `--mac-ip`)
- Removes the `wayvnc-headless` service from the original dual-display setup, if present

## Security

There is no VNC password. Access is limited by:

1. binding to the Tailscale address only (never `0.0.0.0`)
2. your Tailscale network containing only your own devices (check for shared nodes and invited users)
3. optionally, the ufw rule allowing only the MacBook

Never expose port 5900 with `tailscale funnel` or `tailscale serve`.

## Notes

- **Local keyboard and mouse are dead while the Mac is connected.** If you're at the desk, close
  the viewer on the Mac (quit it, not just the window) to get them back.
- Some viewers keep the connection open after the window closes. The machine then stays in
  remote mode until the viewer quits.
- Set up SSH as a fallback (`sudo tailscale set --ssh`). `ssh <host> vnc-remote off` recovers
  from anything.
- Omarchy's lock turns the display off after locking; move the mouse to see the lock screen.

## License

MIT. See [LICENSE](LICENSE).
