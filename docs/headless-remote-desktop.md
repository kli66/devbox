# Headless remote desktop options for devbox

**Decision:** devbox now uses GDM and system GNOME Remote Login. See the [host setup instructions](../README.md#headless-gnome-remote-login). The comparison below describes the original configuration.

Research date: 2026-12-28. Original scope: a cold-boot reachable desktop on Silverblue 44 with greetd/niri+DMS, GDM disabled, no monitor and no prior local login; LAN `192.168.2.0/24`; SSH and Cockpit already in scope; Remmina client. These options are compared without assuming that one user can safely run concurrent local and remote desktops.

## Summary

| Option | Cold boot without local login | Authentication | Reconnect | Fit with devbox |
|---|---|---|---|---|
| GNOME Remote Desktop, system/GDM | Yes, with GDM and `gnome-remote-desktop.service` enabled | TLS RDP; system-wide credentials to GDM, then user login | GDM-managed remote displays; reauthentication support exists, retention should be tested | **Preferred for on-demand Wayland login**: replaces greetd with GDM; remote sessions use GNOME |
| GNOME Remote Desktop, single-user headless | Not out of the box: needs an independently started GNOME/Mutter headless session | TLS RDP with credentials configured through `grdctl --headless` | Same running user session/daemon; lost if that session/daemon ends | Requires building a custom headless GNOME session at boot |
| xrdp + xorgxrdp + Xfce | Yes: xrdp and xrdp-sesman start at multi-user/network-online | PAM login as `kai`; RDP TLS; independent of SSH keys | Built-in; disconnected sessions are retained by default | Not recommended: adds a full Xorg server and Xfce for remote access |
| Headless sway + wayvnc | Only with a custom boot-time unit | VNC auth/TLS or SSH tunnel; localhost-only by default | Attaches to the running sway session; compositor/service restart loses it | Viable VNC fallback; needs separate sway session (not niri) and custom service |

## 1. GNOME Remote Desktop: system/GDM remote login

GNOME Remote Desktop supports a headless multi-user remote-login mode by integrating with GDM; this mode is RDP-only. The client first authenticates with a system-wide password to reach the graphical login screen, then logs in with user credentials [1]. The upstream setup enables both `gdm.service` and `gnome-remote-desktop.service` [1]. The system unit runs the daemon as the `gnome-remote-desktop` user and is wanted by `graphical.target` [3]. GDM creates a remote display for the connection [4]; its session choice is limited to desktop files carrying `X-GDM-CanRunHeadless=true` [5]. On the installed Fedora 44 host, `gnome.desktop` carries that key, while that host's `niri.desktop` does not, so this path is a GNOME/GDM remote login rather than a niri remote session.

- **Cold boot:** works without a local login once GDM and the system service are enabled. On devbox this is a login-stack switch: the previous image disabled GDM and used greetd.
- **Authentication:** RDP TLS plus the two-stage system password and GDM user password described upstream [1]. Configure with `grdctl --system` [1].
- **Reconnect:** GDM creates and manages remote display sessions, and GDM has a reauthentication path for existing/frozen user sessions [4][7]. Verify actual retention after a client drop; the upstream README does not promise that a disconnected session survives every failure.
- **Concurrency:** GDM remote sessions are separate desktop sessions. Do not assume that a GDM remote login for `kai` can coexist with a greetd/niri login for `kai`: they compete for the same user account, D-Bus/user services, and home-session state. Treat it as single-session-per-user unless explicitly tested.

## 2. GNOME Remote Desktop: single-user headless

The single-user headless mode is a GNOME Remote Desktop server running in an **independently set up headless graphical user session** [1]. The installed user unit is `gnome-remote-desktop-headless.service` (`WantedBy=gnome-session.target`, `Conflicts=gnome-remote-desktop.service`) [2]. The headless daemon is a user-mode GRD daemon that acquires Mutter Remote Desktop/ScreenCast proxies [6], so it is not a standalone compositor.

- **Cold boot:** not a turnkey solution. Enabling a user unit requires a user systemd manager, and `WantedBy=gnome-session.target` only starts it when a GNOME session target is already being started. With greetd and no local graphical login, nothing starts GNOME or Mutter automatically. A custom system/user unit would have to start a headless GNOME session at boot and then the GRD user service.
- **Authentication:** configure TLS and GRD credentials with `grdctl --headless rdp ...`, or VNC password with `grdctl --headless vnc ...` [1]. This is GRD's configured credential store, not an xrdp/GDM PAM login flow [1][8].
- **Reconnect:** a single long-running user daemon/session. Reconnecting to it while the GNOME session and daemon remain alive reaches the same remote desktop; if the headless compositor or daemon stops, there is no session-manager recovery layer.
- **Concurrency:** explicitly a single-user/single-session mode. Do not run it alongside a second desktop session for the same user.

## 3. xrdp + xorgxrdp + Xfce

Fedora 44 still packages Xorg and the Xorg xrdp backend. The Fedora package pages list `xorg-x11-server-Xorg` [16], `xrdp` [17], `xorgxrdp` [18], and `xfce4-session` [19] for Fedora 44. A local Fedora 44 `dnf --assumeno install xrdp xorgxrdp xfce4-session xfwm4` resolved `xrdp-0:0.10.7-1.fc44`, `xorgxrdp-0:0.10.5-1.fc44`, `xorg-x11-server-Xorg-0:21.1.26-1.fc44`, and `xfce4-session-0:4.20.3-2.fc44`. This check describes the research host, not a deployed devbox. The proposed backend requires a full Xorg server, not just Xwayland for individual applications.

Upstream xrdp recommends `xrdp` plus `xorgxrdp` for the full Xorg experience and falls back to Xvnc otherwise; its feature list includes reconnecting to an existing session and session resizing [8][12].

- **Cold boot:** `xrdp.service` is `WantedBy=multi-user.target`, requires `xrdp-sesman.service`, and is ordered after `network-online.target` [10]; `xrdp-sesman.service` is bound to xrdp [11]. It starts without a local graphical login and creates an Xorg/Xfce session when a client connects. It does not require GDM and can coexist with greetd.
- **Authentication:** xrdp-sesman authenticates the Unix account through PAM, so Remmina uses the `kai` system password (not the SSH key) [22]. RDP transport is TLS by default [8]. Do not run xrdp alongside GNOME Remote Login on the same port.
- **Reconnect:** upstream supports reconnecting to existing sessions [8]. Defaults retain disconnected sessions (`KillDisconnected=false`, `DisconnectedTimeLimit=0`) and allocate by `Policy=Default`, i.e. per user and bits-per-pixel [9]. Reconnecting with the same user should attach to that retained Xfce session; a reboot starts fresh.
- **Concurrency:** xrdp's session policy applies to xrdp sessions, not to the local niri session. A remote Xfce session for `kai` alongside a local greetd/niri session for `kai` is a second same-user desktop, with shared home, D-Bus, keyring, portal, and user-service state. Do not assume that combination is safe. Prefer remote-only use, log out the local session first, or use a separate remote account.

## 4. Headless sway + wayvnc

Fedora 44 provides `sway` [20] and `wayvnc` [21]; neither is installed on devbox today. wayvnc is a VNC server for **wlroots-based** compositors (GNOME, KDE, and Weston are explicitly unsupported), attaches to a running Wayland session, creates virtual input devices, and exposes one display; the session may be headless [13]. It is not a way to attach VNC to the existing niri desktop; this option starts a separate sway session.

- **Cold boot:** no packaged cold-boot service is provided. wayvnc's FAQ gives the manual recipe: start sway with `WLR_BACKENDS=headless` and `WLR_LIBINPUT_NO_DEVICES=1`, then set `WAYLAND_DISPLAY=wayland-1` (or `wayland-0` on older sway) and start wayvnc [14]. wlroots documents `WLR_BACKENDS=headless` and `WLR_HEADLESS_OUTPUTS` [15]. Making that happen before login requires a custom unit (and a running user manager with lingering if it is a user service), plus environment/session setup for `kai`.
- **Authentication:** wayvnc listens on localhost by default. Exposing it on the LAN requires explicit `address=0.0.0.0` plus configured authentication, using VeNCrypt/TLS or RSA-AES; upstream recommends SSH tunneling with a localhost listener as the best protection [13]. This is VNC for Remmina, not RDP, and does not use the system login password unless PAM auth is separately configured.
- **Reconnect:** wayvnc attaches to the running sway session [13], so a new VNC connection can rejoin while both sway and wayvnc stay alive. A sway/wayvnc restart loses the desktop; there is no GDM/xrdp-style session manager.
- **Concurrency:** another same-user desktop risk. The headless sway session is separate from greetd/niri and shares the same account's runtime/DBus/home state; avoid assuming they can run concurrently.

## Cross-cutting conclusions

1. **Keep the LAN boundary.** Restrict direct RDP on TCP 3389 to `192.168.2.0/24`. For VNC, prefer localhost plus SSH tunneling. The existing SSH and Cockpit rules do not cover RDP or VNC.
2. **Do not assume same-user concurrency.** The upstream models here are single-user headless sessions, GDM remote sessions, xrdp sessions, or a sway session. None promises a merged or safely concurrent local niri + remote desktop for the same Unix user. Choose remote-only operation, a dedicated remote account, or explicitly log out the local session.
3. **Recommendation for devbox:** use GNOME Remote Login with GDM for an on-demand Wayland desktop after cold boot [1]. This reuses Silverblue's GNOME desktop rather than adding Xorg and Xfce. Test local niri login through GDM and remote reconnection before replacing greetd. If greetd must stay, consider headless Sway with WayVNC over SSH. That requires a separate compositor session, not just a VNC listener.

## Sources

1. [GNOME Remote Desktop 50.0 README](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/blob/50.0/README.md) — modes, RDP-only GDM remote login, two-stage auth, `grdctl` setup, single-user headless definition.
2. [GRD headless user unit, 50.0](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/blob/50.0/data/gnome-remote-desktop-headless.service.in) — `WantedBy=gnome-session.target`, `Conflicts=gnome-remote-desktop.service`.
3. [GRD system unit, 50.0](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/blob/50.0/data/gnome-remote-desktop-system.service.in) — system daemon and `graphical.target`.
4. [GDM remote display factory, 50.3](https://gitlab.gnome.org/GNOME/gdm/-/blob/50.3/daemon/gdm-remote-display-factory.c) — GDM creates remote displays.
5. [GDM session selection, 50.3](https://gitlab.gnome.org/GNOME/gdm/-/blob/50.3/daemon/gdm-session.c) — `X-GDM-CanRunHeadless` check.
6. [GRD user daemon, 50.0](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/blob/50.0/src/grd-daemon-user.c) — user/headless daemon acquires Mutter proxies.
7. [GDM manager, 50.3](https://gitlab.gnome.org/GNOME/gdm/-/blob/50.3/daemon/gdm-manager.c) — reauthentication channel support.
8. [xrdp README](https://github.com/neutrinolabs/xrdp/blob/devel/README.md) — xorgxrdp recommendation, reconnect/resize features, TLS by default.
9. [xrdp sesman defaults](https://github.com/neutrinolabs/xrdp/blob/devel/sesman/sesman.ini.in) — `KillDisconnected=false`, `DisconnectedTimeLimit=0`, `Policy=Default`.
10. [xrdp unit](https://github.com/neutrinolabs/xrdp/blob/devel/instfiles/xrdp.service.in) — multi-user/network-online dependencies.
11. [xrdp-sesman unit](https://github.com/neutrinolabs/xrdp/blob/devel/instfiles/xrdp-sesman.service.in).
12. [xorgxrdp](https://github.com/neutrinolabs/xorgxrdp).
13. [wayvnc README](https://github.com/any1/wayvnc/blob/master/README.md) — wlroots-only, headless support, localhost default, TLS/RSA-AES and SSH tunnel guidance.
14. [wayvnc FAQ](https://github.com/any1/wayvnc/blob/master/FAQ.md) — `WLR_BACKENDS=headless`, `WLR_LIBINPUT_NO_DEVICES=1`, `WAYLAND_DISPLAY`.
15. [wlroots environment variables](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/master/docs/env_vars.md) — headless backend and output count.
16. [Fedora package: xorg-x11-server-Xorg](https://packages.fedoraproject.org/pkgs/xorg-x11-server/xorg-x11-server-Xorg/).
17. [Fedora package: xrdp](https://packages.fedoraproject.org/pkgs/xrdp/xrdp/).
18. [Fedora package: xorgxrdp](https://packages.fedoraproject.org/pkgs/xorgxrdp/xorgxrdp/).
19. [Fedora package: xfce4-session](https://packages.fedoraproject.org/pkgs/xfce4-session/xfce4-session/).
20. [Fedora package: sway](https://packages.fedoraproject.org/pkgs/sway/sway/).
21. [Fedora package: wayvnc](https://packages.fedoraproject.org/pkgs/wayvnc/wayvnc/).
22. [xrdp PAM verification](https://github.com/neutrinolabs/xrdp/blob/devel/sesman/libsesman/verify_user_pam.c) — `pam_authenticate` in xrdp-sesman.
