# Headless remote login

Use [GNOME Remote Login](https://github.com/GNOME/gnome-remote-desktop/blob/50.0/README.md#headless-multi-user-remote-login) with GDM. The system service accepts RDP connections after boot without a monitor, automatic login or an existing desktop. Desktop sharing alone cannot start that session.

Remote users authenticate with the RDP credentials first, then sign in through GDM. The remote desktop uses GNOME Wayland. Local users can select niri with DMS. This avoids adding a separate Xorg desktop for remote access.

Keep private keys and credentials on each host. See [setup and verification](../README.md#headless-gnome-remote-login).
