#!/usr/bin/env bash
set -euo pipefail

mkdir -p openwrt/files/etc/uci-defaults openwrt/package

# Клонирование темы luci-theme-7dollar в дерево пакетов OpenWrt
if command -v git >/dev/null 2>&1 && [ ! -d "openwrt/package/luci-theme-7dollar" ]; then
  git clone --depth=1 https://github.com/itsmaiGe/luci-theme-7dollar.git openwrt/package/luci-theme-7dollar
fi

LAN_IP_VAL="$(printf '%s' "${LAN_IP:-192.168.10.1}" | tr -d '"')"
LAN_NETMASK_VAL="$(printf '%s' "${LAN_NETMASK:-255.255.255.0}" | tr -d '"')"
HOSTNAME_VAL="$(printf '%s' "${HOSTNAME:-WAVLINK}" | tr -d '"')"
TIMEZONE_VAL="$(printf '%s' "${TIMEZONE:-MSK-3}" | tr -d '"')"
ZONENAME_VAL="$(printf '%s' "${ZONENAME:-Europe/Moscow}" | tr -d '"')"
WIFI_SSID_VAL="$(printf '%s' "${WIFI_SSID:-WAVLINK-Mesh}" | tr -d '"')"
WIFI_KEY_VAL="$(printf '%s' "${WIFI_KEY:-}" | tr -d '"')"
WIFI_SAME_SSID_VAL="$(printf '%s' "${WIFI_SAME_SSID:-true}" | tr -d '"')"
LOCAL_DOMAIN_VAL="$(printf '%s' "${LOCAL_DOMAIN:-wifi.wavlink.com}" | tr -d '"')"
ROOT_PASSWORD_VAL="$(printf '%s' "${ROOT_PASSWORD:-admin}" | tr -d '"')"

cat << EOF > openwrt/files/etc/uci-defaults/98-custom-settings
#!/bin/sh

LAN_IP='${LAN_IP_VAL}'
LAN_NETMASK='${LAN_NETMASK_VAL}'
HOSTNAME='${HOSTNAME_VAL}'
TIMEZONE='${TIMEZONE_VAL}'
ZONENAME='${ZONENAME_VAL}'
WIFI_SSID='${WIFI_SSID_VAL}'
WIFI_KEY='${WIFI_KEY_VAL}'
WIFI_SAME_SSID='${WIFI_SAME_SSID_VAL}'
LOCAL_DOMAIN='${LOCAL_DOMAIN_VAL}'
ROOT_PASSWORD='${ROOT_PASSWORD_VAL}'

# 1. LAN, имя хоста и часовой пояс
[ -n "\$LAN_IP" ] && uci set network.lan.ipaddr="\$LAN_IP"
[ -n "\$LAN_NETMASK" ] && uci set network.lan.netmask="\$LAN_NETMASK"
[ -n "\$HOSTNAME" ] && uci set system.@system[0].hostname="\$HOSTNAME"
[ -n "\$TIMEZONE" ] && uci set system.@system[0].timezone="\$TIMEZONE"
[ -n "\$ZONENAME" ] && uci set system.@system[0].zonename="\$ZONENAME"
uci commit network
uci commit system

# 2. Регион RU для Wi-Fi и (при заданных переменных) включение сетей + SSID/пароль
idx=0
for dev in \$(uci show wireless | sed -n "s/^wireless\.\([^=]*\)=wifi-device\$/\1/p"); do
  uci set "wireless.\$dev.country=RU"
  band=\$(uci -q get "wireless.\$dev.band" || true)

  if [ -n "\$WIFI_SSID" ] && [ \${#WIFI_KEY} -ge 8 ]; then
    uci set "wireless.\$dev.disabled=0"

    ssid_cur="\$WIFI_SSID"
    if [ "\$WIFI_SAME_SSID" != "true" ] && [ "\$band" = "5g" ]; then
      ssid_cur="\${WIFI_SSID}_5G"
    fi

    iface=\$(uci show wireless | sed -n "s/^wireless\.\([^=]*\)=wifi-iface\$/\1/p" | sed -n "\$((idx + 1))p")
    if [ -n "\$iface" ]; then
      uci set "wireless.\$iface.disabled=0"
      uci set "wireless.\$iface.encryption=psk2"
      uci set "wireless.\$iface.key=\$WIFI_KEY"
      uci set "wireless.\$iface.ssid=\$ssid_cur"
    fi
  fi

  idx=\$((idx + 1))
done
uci commit wireless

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

# 5. Русский язык в LuCI, если установлен пакет локализации
if { command -v apk >/dev/null 2>&1 && apk info -e luci-i18n-base-ru >/dev/null 2>&1; } || \
   { command -v opkg >/dev/null 2>&1 && opkg status luci-i18n-base-ru 2>/dev/null | grep -q "Status:.*installed"; }; then
  uci set luci.main.lang='ru'
  uci commit luci
fi

# 6. Настройка и активация темы 7Dollar (палитра Mist, светлый режим)
if [ -d /www/luci-static/7dollar ]; then
  cat <<'DOLLAR_EOF' > /etc/config/7dollar
config theme 'main'
    option palette 'mist'
    option mode 'light'
DOLLAR_EOF

  uci set luci.themes.7Dollar='/luci-static/7dollar'
  uci set luci.main.mediaurlbase='/luci-static/7dollar'
  uci commit luci
fi

# 7. Удаление несуществующего удалённого фида amneziawg из distfeeds.list
if [ -f /etc/apk/repositories.d/distfeeds.list ]; then
  sed -i '/\/amneziawg\/packages\.adb/d' /etc/apk/repositories.d/distfeeds.list
  rm -rf /var/cache/apk/*
fi

exit 0
EOF

chmod +x openwrt/files/etc/uci-defaults/98-custom-settings
