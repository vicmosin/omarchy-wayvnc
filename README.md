# omarchy-wayvnc

Remote desktop from one MacBook Pro to an [Omarchy](https://omarchy.org/) (Hyprland) machine over Tailscale.

One **virtual screen** sized for the MacBook (scale 2, sharp on Retina) is served by
[WayVNC](https://github.com/any1/wayvnc) on the machine's Tailscale address. The real
monitor isn't captured and can be switched off while you work remotely.

Inspired by [thariman/wayvnc-omarchy](https://github.com/thariman/wayvnc-omarchy) (MIT).
This version drops the dual-display setup for a single virtual screen and targets
Hyprland's Lua config (Hyprland 0.57+ on current Omarchy).

## Requirements

- Omarchy with Hyprland's Lua config (`~/.config/hypr/monitors.lua`)
- Tailscale up on both machines
- `jq` (ships with Omarchy); `wayvnc` is installed by the script
- A VNC viewer on the Mac (TigerVNC or RealVNC Viewer recommended)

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

```bash
vnc-remote on       # turn off the real monitor; all workspaces move to the VNC screen
vnc-remote off      # real monitor back (reloads Hyprland config)
vnc-remote status
```

On the Mac, connect to `vnc://<tailscale-ip>:5900` and make the viewer full screen.

## What it changes

- `~/.config/wayvnc/config`: bound to the Tailscale IP, port 5900, **no VNC password**
- `~/.config/hypr/monitors.lua`: a marked block with the mode rule for `HEADLESS-*` (a backup is made first)
- `~/.config/systemd/user/wayvnc.service` and `~/.local/bin/omarchy-wayvnc-start`
- `~/.local/bin/vnc-remote`
- ufw rules for port 5900 (only with `--mac-ip`)
- Removes the `wayvnc-headless` service from the original dual-display setup, if present

## Security

There is no VNC password. Access is limited by:

1. binding to the Tailscale address only (never `0.0.0.0`)
2. your Tailscale network containing only your own devices (check for shared nodes and invited users)
3. optionally, the ufw rule allowing only the MacBook

Never expose port 5900 with `tailscale funnel` or `tailscale serve`.

## Notes

- Set up SSH before relying on `vnc-remote on` (`sudo tailscale set --ssh`). If VNC breaks
  while the real monitor is off, `ssh <host> vnc-remote off` recovers.
- Saving any Hyprland config file reloads it, which turns the real monitor back on.
  Run `vnc-remote on` again if you need it off.
- Screen lock and idle work normally; unlock through VNC.

## License

MIT. See [LICENSE](LICENSE).
