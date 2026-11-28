#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

BOOTSTRAP_USER="${DO2_BOOTSTRAP_USER:-vagrant}"
BOOTSTRAP_PASSWORD="${DO2_BOOTSTRAP_PASSWORD:-vagrant}"
LAB_USER="${DO2_LAB_USER:-$BOOTSTRAP_USER}"
LAB_PASSWORD="${DO2_LAB_PASSWORD:-$BOOTSTRAP_PASSWORD}"

if [[ ! "$BOOTSTRAP_USER" =~ ^[a-z_][a-z0-9_-]*\$?$ ]]; then
  echo "Invalid bootstrap username: $BOOTSTRAP_USER" >&2
  exit 1
fi
if [[ ! "$LAB_USER" =~ ^[a-z_][a-z0-9_-]*\$?$ ]]; then
  echo "Invalid lab username: $LAB_USER" >&2
  exit 1
fi

if ! id "$LAB_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --groups sudo "$LAB_USER"
else
  usermod --append --groups sudo "$LAB_USER"
fi

if ! id "$BOOTSTRAP_USER" >/dev/null 2>&1; then
  echo "Bootstrap user does not exist in the base box: $BOOTSTRAP_USER" >&2
  exit 1
fi

LAB_HOME="$(getent passwd "$LAB_USER" | cut -d: -f6)"
if [ -z "$LAB_HOME" ]; then
echo "Could not resolve home directory for $LAB_USER" >&2
  exit 1
fi

install -d -m 700 -o "$LAB_USER" -g "$LAB_USER" "$LAB_HOME/.ssh"

# Provisioning is retried because it runs independently on every VM.
for attempt in 1 2 3 4 5; do
  if apt-get update -y; then
    break
  fi
  if [ "$attempt" = 5 ]; then
    echo "apt-get update failed after 5 attempts" >&2
    exit 1
  fi
  sleep 5
done

apt-get install -y --no-install-recommends \
  iproute2 iputils-ping ipcalc net-tools \
  iperf3 nmap traceroute tcpdump \
  iptables netplan.io \
  isc-dhcp-server isc-dhcp-client apache2 \
  telnet openssh-server sshpass curl vim nano jq

systemctl disable --now isc-dhcp-server.service 2>/dev/null || true
systemctl disable --now apache2.service 2>/dev/null || true

cat >/etc/ssh/sshd_config.d/00-do2-lab.conf <<EOF
PasswordAuthentication yes
KbdInteractiveAuthentication no
PubkeyAuthentication no
AuthenticationMethods password
AllowUsers $BOOTSTRAP_USER $LAB_USER
AllowTcpForwarding yes
GatewayPorts yes
EOF
rm -f /etc/ssh/sshd_config.d/99-do2-lab.conf
printf '%s:%s\n' "$BOOTSTRAP_USER" "$BOOTSTRAP_PASSWORD" | chpasswd
printf '%s:%s\n' "$LAB_USER" "$LAB_PASSWORD" | chpasswd
systemctl restart ssh.service 2>/dev/null || true
# Do not leave the Vagrant public key as a second authentication method.
BOOTSTRAP_HOME="$(getent passwd "$BOOTSTRAP_USER" | cut -d: -f6)"
rm -f "$BOOTSTRAP_HOME/.ssh/authorized_keys"
if [ "$LAB_HOME" != "$BOOTSTRAP_HOME" ]; then
  rm -f "$LAB_HOME/.ssh/authorized_keys"
fi

mkdir -p /opt/do2-lab

# VirtualBox may call the adapters enp0s3/enp0s8 or eth0/eth1.  Detect the
# management adapter from the default route and use the remaining adapters as
# the isolated lab links.
MGMT_IF="$(ip -4 route get 10.0.2.2 | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
mapfile -t LAB_IFACES < <(for path in /sys/class/net/*; do
  iface="${path##*/}"
  [ "$iface" = lo ] && continue
  [ "$iface" = "$MGMT_IF" ] && continue
  printf '%s\n' "$iface"
done | sort)

if [ "${#LAB_IFACES[@]}" -lt 1 ]; then
  echo "No lab interface found; VirtualBox internal adapters are missing" >&2
  exit 1
fi

NODE="$(hostname -s)"
LAB1="${LAB_IFACES[0]}"
LAB2="${LAB_IFACES[1]:-}"

cat >/opt/do2-lab/network-plan.txt <<EOF
node=$NODE
management=$MGMT_IF
lab1=$LAB1
lab2=$LAB2
EOF

rm -f /etc/netplan/99-do2-lab.yaml
cat >/etc/netplan/00-installer-config.yaml <<EOF
network:
  version: 2
  renderer: networkd
  ethernets:
EOF

add_netplan_iface() {
  local iface="$1" address="$2" gateway="${3:-}"
  cat >>/etc/netplan/00-installer-config.yaml <<EOF
    $iface:
      dhcp4: false
      addresses: [$address]
EOF
  if [ -n "$gateway" ]; then
    cat >>/etc/netplan/00-installer-config.yaml <<EOF
      routes:
        - to: 0.0.0.0/0
          via: $gateway
          metric: 100
EOF
  fi
}

case "$NODE" in
  ws1)
    add_netplan_iface "$LAB1" "192.168.100.10/16"
    ;;
  ws2)
    add_netplan_iface "$LAB1" "172.24.116.8/12"
    ;;
  ws11)
    add_netplan_iface "$LAB1" "10.10.0.2/18" "10.10.0.1"
    ;;
  r1)
    [ -n "$LAB2" ] || { echo "r1 requires two lab interfaces" >&2; exit 1; }
    add_netplan_iface "$LAB1" "10.10.0.1/18"
    add_netplan_iface "$LAB2" "10.100.0.11/16"
    cat >>/etc/netplan/00-installer-config.yaml <<EOF
      routes:
        - to: 10.20.0.0/26
          via: 10.100.0.12
EOF
    ;;
  r2)
    [ -n "$LAB2" ] || { echo "r2 requires two lab interfaces" >&2; exit 1; }
    add_netplan_iface "$LAB1" "10.100.0.12/16"
    add_netplan_iface "$LAB2" "10.20.0.1/26"
    cat >>/etc/netplan/00-installer-config.yaml <<EOF
      routes:
        - to: 10.10.0.0/18
          via: 10.100.0.11
EOF
    ;;
  ws21)
    add_netplan_iface "$LAB1" "10.20.0.2/26" "10.20.0.1"
    ;;
  ws22)
    add_netplan_iface "$LAB1" "10.20.0.10/26" "10.20.0.1"
    ;;
  *)
    echo "Unknown DO2 node: $NODE" >&2
    exit 1
    ;;
esac

chmod 600 /etc/netplan/00-installer-config.yaml
# Some Ubuntu boxes also ship 01-netcfg.yaml.  Netplan warns about any
# world-readable YAML, so make every Netplan file private before applying it.
find /etc/netplan -maxdepth 1 -type f -name '*.yaml' -exec chmod 600 {} +

# Keep the Vagrant management route available for provisioning, but make it
# less preferred than the laboratory routes.  This file is separate from the
# student-facing lab configuration so `cat /etc/netplan/00-installer-config.yaml`
# continues to show only the assignment network.
cat >/etc/netplan/98-do2-management.yaml <<EOF
network:
  version: 2
  renderer: networkd
  ethernets:
    $MGMT_IF:
      dhcp4: true
      dhcp4-overrides:
        route-metric: 5000
EOF
chmod 600 /etc/netplan/98-do2-management.yaml

cat >/usr/local/sbin/do2-mgmt-route-metric.sh <<'EOF'
#!/usr/bin/env bash
set -u
mgmt="$(awk -F= '$1=="management" {print $2}' /opt/do2-lab/network-plan.txt 2>/dev/null || true)"
[ -n "$mgmt" ] || exit 0
for attempt in 1 2 3 4 5; do
  line="$(ip -4 route show default dev "$mgmt" | head -n1 || true)"
  via="$(awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}' <<<"$line")"
  if [ -n "$via" ]; then
    while ip route del default dev "$mgmt" 2>/dev/null; do :; done
    ip route add default via "$via" dev "$mgmt" metric 5000 || true
  fi
  ip -4 route show default dev "$mgmt" | grep -q 'metric 5000' && exit 0
  sleep 1
done
EOF
chmod +x /usr/local/sbin/do2-mgmt-route-metric.sh

cat >/usr/local/sbin/do2-network.sh <<'EOF'
#!/usr/bin/env bash
set -u
NODE="$(hostname -s)"
MGMT_IF="$(ip -4 route get 10.0.2.2 | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
mapfile -t LAB_IFACES < <(for path in /sys/class/net/*; do
  iface="${path##*/}"
  [ "$iface" = lo ] && continue
  [ "$iface" = "$MGMT_IF" ] && continue
  printf '%s\n' "$iface"
done | sort)
LAB1="${LAB_IFACES[0]:-}"
LAB2="${LAB_IFACES[1]:-}"

up() { ip link set "$1" up 2>/dev/null || true; }
addr() { ip addr replace "$2" dev "$1" 2>/dev/null || true; }
route() { ip route replace "$@" 2>/dev/null || true; }

for iface in "${LAB_IFACES[@]}"; do
  up "$iface"
  ip addr flush dev "$iface" scope global 2>/dev/null || true
done

case "$NODE" in
  ws1)  addr "$LAB1" 192.168.100.10/16; route 172.16.0.0/12 dev "$LAB1" ;;
  ws2)  addr "$LAB1" 172.24.116.8/12; route 192.168.0.0/16 dev "$LAB1" ;;
  ws11) addr "$LAB1" 10.10.0.2/18; route default via 10.10.0.1 dev "$LAB1" metric 100 ;;
  r1)   addr "$LAB1" 10.10.0.1/18; addr "$LAB2" 10.100.0.11/16; route 10.20.0.0/26 via 10.100.0.12 dev "$LAB2"; sysctl -q -w net.ipv4.ip_forward=1 ;;
  r2)   addr "$LAB1" 10.100.0.12/16; addr "$LAB2" 10.20.0.1/26; route 10.10.0.0/18 via 10.100.0.11 dev "$LAB1"; sysctl -q -w net.ipv4.ip_forward=1 ;;
  ws21) addr "$LAB1" 10.20.0.2/26; route default via 10.20.0.1 dev "$LAB1" metric 100 ;;
  ws22) addr "$LAB1" 10.20.0.10/26; route default via 10.20.0.1 dev "$LAB1" metric 100 ;;
esac

/usr/local/sbin/do2-mgmt-route-metric.sh || true
EOF
chmod +x /usr/local/sbin/do2-network.sh

cat >/etc/systemd/system/do2-mgmt-route-metric.service <<'EOF'
[Unit]
Description=Give Vagrant management default route a high metric
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/do2-mgmt-route-metric.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

cat >/etc/systemd/system/do2-network.service <<'EOF'
[Unit]
Description=Configure DO2 isolated laboratory network
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/do2-network.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

if [ "$NODE" = r1 ] || [ "$NODE" = r2 ]; then
  # The assignment explicitly requires the persistent setting in
  # /etc/sysctl.conf, not only in a drop-in under /etc/sysctl.d.
  grep -qxF 'net.ipv4.ip_forward = 1' /etc/sysctl.conf || \
    printf '\nnet.ipv4.ip_forward = 1\n' >>/etc/sysctl.conf
fi

if [ "$NODE" = r1 ]; then
  WS11_MAC="10:10:10:10:10:ba"
  cat >/etc/dhcp/dhcpd.conf <<EOF
authoritative;
default-lease-time 600;
max-lease-time 7200;
subnet 10.10.0.0 netmask 255.255.192.0 {
  range 10.10.0.20 10.10.0.60;
  option routers 10.10.0.1;
  option domain-name-servers 1.1.1.1, 8.8.8.8;
}
host ws11 {
  hardware ethernet $WS11_MAC;
  fixed-address 10.10.0.2;
}
EOF
else
  cat >/etc/dhcp/dhcpd.conf <<EOF
authoritative;
default-lease-time 600;
max-lease-time 7200;
subnet 10.20.0.0 netmask 255.255.255.192 {
  range 10.20.0.20 10.20.0.50;
  option routers 10.20.0.1;
  option domain-name-servers 1.1.1.1, 8.8.8.8;
}
EOF
fi
if [ "$NODE" = r2 ]; then
  printf 'INTERFACESv4="%s"\n' "$LAB2" >/etc/default/isc-dhcp-server
elif [ "$NODE" = r1 ]; then
  printf 'INTERFACESv4="%s"\n' "$LAB1" >/etc/default/isc-dhcp-server
fi

# Web nodes are ready for the NAT and tunnel exercises.  The service stays
# disabled until the corresponding part explicitly starts it.
cat >/etc/apache2/ports.conf <<'EOF'
Listen 80
<IfModule ssl_module>
    Listen 443
</IfModule>
<IfModule mod_gnutls.c>
    Listen 443
</IfModule>
EOF

cat >/etc/firewall.sh <<'EOF'
#!/usr/bin/env bash
set -e
iptables -F
iptables -X
iptables -t nat -F
iptables -t nat -X
iptables -P INPUT ACCEPT
iptables -P OUTPUT ACCEPT
iptables -P FORWARD ACCEPT
# Management access remains available for Vagrant.  Part 4 can tighten the
# lab-side policy without locking the runner out of the VM.
iptables -A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
iptables -A INPUT -p icmp --icmp-type echo-request -j ACCEPT
EOF
chmod +x /etc/firewall.sh

cat >/usr/local/sbin/do2-nat-firewall.sh <<'EOF'
#!/usr/bin/env bash
set -e
iptables -F
iptables -X
iptables -t nat -F
iptables -t nat -X
iptables -P INPUT ACCEPT
iptables -P OUTPUT ACCEPT
iptables -P FORWARD DROP
iptables -A FORWARD -p icmp -j ACCEPT
iptables -A FORWARD -i eth2 -o eth1 -s 10.20.0.0/26 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -i eth1 -o eth2 -d 10.20.0.0/26 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -i eth2 -o eth1 -p tcp --dport 22 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -i eth1 -o eth2 -p tcp --sport 22 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -i eth1 -o eth2 -d 10.20.0.10 -p tcp --dport 80 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -i eth2 -o eth1 -s 10.20.0.10 -p tcp --sport 80 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -t nat -A POSTROUTING -s 10.20.0.0/26 -o eth1 -j MASQUERADE
iptables -t nat -A PREROUTING -i eth1 -p tcp --dport 8080 -j DNAT --to-destination 10.20.0.10:80
EOF
chmod +x /usr/local/sbin/do2-nat-firewall.sh

cat >/opt/do2-lab/README <<EOF
This VM is managed by the DO2 lab runner.
Adapter 1 ($MGMT_IF) is Vagrant management NAT.
Lab adapter 1: $LAB1
Lab adapter 2: ${LAB2:-not used}
The automatic network plan is in /opt/do2-lab/network-plan.txt.
EOF

systemctl daemon-reload
systemctl enable do2-mgmt-route-metric.service do2-network.service
systemctl restart do2-mgmt-route-metric.service || true
systemctl restart do2-network.service
netplan generate 2>/dev/null || true

echo "DO2 bootstrap complete for $NODE ($LAB1 ${LAB2:-})"
