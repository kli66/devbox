#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
etc=files/system/etc
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ssh-keygen -q -t ed25519 -N '' -f "$work/host"
"$(command -v sshd)" -T -f "$etc/ssh/sshd_config.d/00-devbox.conf" -h "$work/host" |
    awk '{$1=tolower($1); print}' > "$work/effective"
allowusers=$(grep '^allowusers ' "$work/effective" | sort)
[[ $allowusers == $'allowusers kai@100.64.0.0/10\nallowusers kai@192.168.2.0/24\nallowusers kai@fd7a:115c:a1e0::/48' ]]
grep -qx 'authenticationmethods publickey' "$work/effective"
grep -qx 'permitrootlogin no' "$work/effective"

python3 - <<'PY'
from configparser import ConfigParser
from ipaddress import ip_address, ip_network
from pathlib import Path
from xml.etree import ElementTree

firewalld = Path('files/system/etc/firewalld')
zones = {p.stem: ElementTree.parse(p).getroot() for p in (firewalld / 'zones').glob('*.xml')}
policies = {p.stem: ElementTree.parse(p).getroot() for p in (firewalld / 'policies').glob('*.xml')}

zone = zones['devbox-ts']
assert zone.get('target') == 'DROP'
assert [i.get('name') for i in zone.findall('interface')] == ['tailscale0']
assert not zone.findall('source')
assert not any(zone.find(tag) is not None for tag in ('rule', 'port', 'service', 'protocol', 'source-port'))
assert [name for name, root in zones.items() if 'tailscale0' in [i.get('name') for i in root.findall('interface')]] == ['devbox-ts']

lan = policies['devbox-lan']
ts_in = policies['devbox-ts-in']
assert int(lan.get('priority')) == -100 and lan.get('target') == 'CONTINUE'
assert lan.find('ingress-zone').get('name') == 'ANY'
assert lan.find('egress-zone').get('name') == 'HOST'
assert int(ts_in.get('priority')) == -200 and int(ts_in.get('priority')) < int(lan.get('priority'))
assert ts_in.get('target') == 'DROP'
assert ts_in.find('ingress-zone').get('name') == 'devbox-ts'
assert ts_in.find('egress-zone').get('name') == 'HOST'

prefixes = {'ipv4': '100.64.0.0/10', 'ipv6': 'fd7a:115c:a1e0::/48'}
ports = (22, 9090, 3389)
expected = {(family, prefix, port) for family, prefix in prefixes.items() for port in ports}
rules = ts_in.findall('rule')
seen = set()
for rule in rules:
    source = rule.find('source')
    dest = rule.find('port')
    assert source is not None and dest is not None
    assert len(rule.findall('port')) == 1 and dest.get('protocol') == 'tcp'
    assert [tag for tag in ('accept', 'drop', 'reject') if rule.find(tag) is not None] == ['accept']
    address = ip_network(source.get('address'))
    assert rule.get('family') == f'ipv{address.version}'
    seen.add((rule.get('family'), str(address), int(dest.get('port'))))
assert seen == expected and len(rules) == len(expected)

def rule_matches(rule, address, port):
    family = rule.get('family')
    if family not in (None, f'ipv{address.version}'):
        return False
    source = rule.find('source')
    if source is not None and address not in ip_network(source.get('address')):
        return False
    dest = rule.find('port')
    if dest is not None and (dest.get('protocol') != 'tcp' or int(dest.get('port')) != port):
        return False
    return True

def policy_decision(policy, address, port):
    for rule in sorted(policy.findall('rule'), key=lambda rule: int(rule.get('priority', '0'))):
        if not rule_matches(rule, address, port):
            continue
        for action in ('accept', 'drop', 'reject'):
            if rule.find(action) is not None:
                return action
    target = policy.get('target', 'CONTINUE')
    return target.lower() if target != 'CONTINUE' else 'continue'

def decision(interface, client, port):
    address = ip_address(client)
    zone = next((name for name, root in zones.items()
                 if interface in [i.get('name') for i in root.findall('interface')]), 'lan')
    for policy in sorted(policies.values(), key=lambda p: int(p.get('priority'))):
        ingress = [e.get('name') for e in policy.findall('ingress-zone')]
        egress = [e.get('name') for e in policy.findall('egress-zone')]
        if 'HOST' not in egress or ('ANY' not in ingress and zone not in ingress):
            continue
        result = policy_decision(policy, address, port)
        if result != 'continue':
            return result
    return 'continue'

tailnet = ('100.64.0.1', '100.127.255.254', 'fd7a:115c:a1e0::1', 'fd7a:115c:a1e0:ffff:ffff:ffff:ffff:ffff')
for port in ports:
    for client in tailnet:
        assert decision('tailscale0', client, port) == 'accept', ('tailnet', client, port)
    for client in ('192.168.2.1', '192.168.2.254', '192.168.1.254', '203.0.113.5', '100.128.0.1', 'fd00::1', 'fd7a:115c:a1e1::1'):
        assert decision('tailscale0', client, port) == 'drop', ('tailnet spoof', client, port)
    for client in ('192.168.2.1', '192.168.2.254'):
        assert decision('lan0', client, port) == 'accept', ('lan', client, port)
    for client in ('192.168.1.254', '192.168.3.1', '203.0.113.5', 'fd00::1', '100.64.0.1', 'fd7a:115c:a1e0::1'):
        assert decision('lan0', client, port) == 'drop', ('lan drop', client, port)
for client in ('100.64.0.1', 'fd7a:115c:a1e0::1'):
    assert decision('tailscale0', client, 443) == 'drop'
assert decision('lan0', '192.168.2.1', 443) == 'continue'
config = ConfigParser(strict=True)
config.read('files/system/etc/systemd/system/cockpit.socket.d/lan.conf')
assert config['Socket']['IPAddressDeny'] == 'any'
allowed = config['Socket']['IPAddressAllow'].split()
assert set(allowed) == {'192.168.2.0/24', '100.64.0.0/10', 'fd7a:115c:a1e0::/48'} and len(allowed) == 3
config = ConfigParser(strict=True)
config.read('files/system/etc/systemd/system/gnome-remote-desktop.service.d/lan.conf')
service = config['Service']
assert service['IPAddressDeny'] == 'any'
allowed = service['IPAddressAllow'].split()
assert set(allowed) == {'192.168.2.0/24', '100.64.0.0/10', 'fd7a:115c:a1e0::/48', 'localhost'} and len(allowed) == 4
PY
echo 'check-lan-maintenance: OK'
