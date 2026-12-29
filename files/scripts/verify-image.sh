#!/usr/bin/env bash
set -euo pipefail

# Inspect the assembled filesystem, not a running systemd manager or build host.
rpm -q smartmontools nvme-cli lm_sensors sysstat iotop-c ethtool pciutils usbutils \
    lsof strace duf ncdu btrfs-progs util-linux cockpit-system cockpit-bridge pcp \
    pcp-system-tools python3-pcp ccache sccache hyperfine perf elfutils jq yq \
    parallel moreutils entr waypipe

# is-enabled with multiple arguments succeeds if *any* of them is enabled.
for unit in sshd.service cockpit.socket gdm.service gnome-remote-desktop.service \
    tailscaled.service firewalld.service smartd.service sysstat-collect.timer \
    pmcd.service pmlogger.service fstrim.timer devbox-btrfs-scrub.timer; do
    if [[ $(systemctl --root=/ is-enabled "$unit") != enabled ]]; then
        echo "Image is missing enabled unit: $unit" >&2
        exit 1
    fi
done

test -x /usr/libexec/devbox-btrfs-scrub
systemd-analyze verify --man=no devbox-btrfs-scrub.timer devbox-btrfs-scrub.service
firewall-offline-cmd --check-config
/usr/bin/python3 -c 'from pcp import pmapi'
# PCP also sources vendor settings, which can take precedence over the unit environment.
grep -qx 'PMCD_LOCAL=1' /etc/sysconfig/pmcd
for logger in pmlogger pmlogger_farm; do
    grep -qx 'PMLOGGER_LOCAL=1' "/etc/sysconfig/$logger"
done
test -s /etc/systemd/journald.conf.d/90-devbox.conf
