#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
etc=files/system/etc
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ssh-keygen -q -t ed25519 -N '' -f "$work/host"
"$(command -v sshd)" -T -f "$etc/ssh/sshd_config.d/00-devbox.conf" -h "$work/host" |
    awk '{$1=tolower($1); print}' > "$work/effective"
[[ $(grep '^allowusers ' "$work/effective") == 'allowusers kai@192.168.2.0/24' ]]
grep -qx 'authenticationmethods publickey' "$work/effective"
grep -qx 'permitrootlogin no' "$work/effective"

python3 - <<'PY'
from configparser import ConfigParser
from ipaddress import ip_address, ip_network
from xml.etree import ElementTree

policy = ElementTree.parse('files/system/etc/firewalld/policies/devbox-lan.xml').getroot()
assert int(policy.get('priority')) < 0 and policy.get('target') == 'CONTINUE'
assert policy.find('ingress-zone').get('name') == 'ANY'
assert policy.find('egress-zone').get('name') == 'HOST'
rules = sorted(policy.findall('rule'), key=lambda rule: int(rule.get('priority', '0')))

def decision(client, port):
    address = ip_address(client)
    for rule in rules:
        if rule.get('family') not in (None, f'ipv{address.version}'):
            continue
        source = rule.find('source')
        if source is not None and address not in ip_network(source.get('address')):
            continue
        dest = rule.find('port')
        if dest.get('protocol') == 'tcp' and int(dest.get('port')) == port:
            return 'accept' if rule.find('accept') is not None else 'drop'
    return 'continue'

for port in (22, 9090, 3389):
    for client in ('192.168.2.1', '192.168.2.254'):
        assert decision(client, port) == 'accept', (client, port)
    for client in ('192.168.1.254', '192.168.3.1', '203.0.113.5', 'fd00::1'):
        assert decision(client, port) == 'drop', (client, port)
assert decision('192.168.2.1', 443) == 'continue'
config = ConfigParser(strict=True)
config.read('files/system/etc/systemd/system/cockpit.socket.d/lan.conf')
assert config['Socket']['IPAddressDeny'] == 'any'
assert config['Socket']['IPAddressAllow'] == '192.168.2.0/24'
config = ConfigParser(strict=True)
config.read('files/system/etc/systemd/system/gnome-remote-desktop.service.d/lan.conf')
service = config['Service']
assert service['IPAddressDeny'] == 'any'
assert service['IPAddressAllow'].split() == ['192.168.2.0/24', 'localhost']
PY
echo 'check-lan-maintenance: OK'
