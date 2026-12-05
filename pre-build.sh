#!/usr/bin/env bash
set -euo pipefail

mkdir -p openwrt/files/etc/uci-defaults

cat << EOF > openwrt/files/etc/uci-defaults/98-custom-settings
#!/bin/sh

LAN_IP='${LAN_IP:-192.168.10.1}'
LAN_NETMASK='${LAN_NETMASK:-255.255.255.0}'
HOSTNAME='${HOSTNAME:-WAVLINK}'
TIMEZONE='${TIMEZONE:-MSK-3}'
ZONENAME='${ZONENAME:-Europe/Moscow}'
WIFI_SSID='${WIFI_SSID:-WAVLINK-Mesh}'
WIFI_KEY='${WIFI_KEY:-}'
LOCAL_DOMAIN='${LOCAL_DOMAIN:-wifi.wavlink.com}'
ROOT_PASSWORD='${ROOT_PASSWORD:-admin}'

# 1. LAN, имя хоста и часовой пояс
[ -n "\$LAN_IP" ] && uci set network.lan.ipaddr="\$LAN_IP"
[ -n "\$LAN_NETMASK" ] && uci set network.lan.netmask="\$LAN_NETMASK"
[ -n "\$HOSTNAME" ] && uci set system.@system[0].hostname="\$HOSTNAME"
[ -n "\$TIMEZONE" ] && uci set system.@system[0].timezone="\$TIMEZONE"
[ -n "\$ZONENAME" ] && uci set system.@system[0].zonename="\$ZONENAME"
uci commit network
uci commit system

# 2. Включение Wi-Fi (2.4 и 5 ГГц) и установка SSID + пароля
if [ -n "\$WIFI_SSID" ] && [ \${#WIFI_KEY} -ge 8 ]; then
  idx=0
  for dev in \$(uci show wireless | sed -n "s/^wireless\.\([^=]*\)=wifi-device\$/\1/p"); do
    uci set "wireless.\$dev.disabled=0"

    iface=\$(uci show wireless | sed -n "s/^wireless\.\([^=]*\)=wifi-iface\$/\1/p" | sed -n "\$((idx + 1))p")
    if [ -n "\$iface" ]; then
      uci set "wireless.\$iface.disabled=0"
      uci set "wireless.\$iface.encryption=psk2"
      uci set "wireless.\$iface.key=\$WIFI_KEY"

      if [ "\$idx" -eq 0 ]; then
        ssid="\$WIFI_SSID"
      else
        ssid="\${WIFI_SSID}_5G"
      fi
      uci set "wireless.\$iface.ssid=\$ssid"
    fi

    idx=\$((idx + 1))
  done
  uci commit wireless
fi

# 3. Локальный домен через dnsmasq
if [ -n "\$LOCAL_DOMAIN" ] && [ -n "\$LAN_IP" ]; then
  uci -q del_list "dhcp.@dnsmasq[0].address=/\${LOCAL_DOMAIN}/\${LAN_IP}"
  uci add_list "dhcp.@dnsmasq[0].address=/\${LOCAL_DOMAIN}/\${LAN_IP}"
  uci commit dhcp
fi

# 4. Пароль для root
if [ -n "\$ROOT_PASSWORD" ]; then
  printf "%s\n%s\n" "\$ROOT_PASSWORD" "\$ROOT_PASSWORD" | passwd root >/dev/null 2>&1
fi

exit 0
EOF

chmod +x openwrt/files/etc/uci-defaults/98-custom-settings
