#!/usr/bin/env bash
set -euo pipefail

mkdir -p openwrt/files/etc/uci-defaults openwrt/files/usr/bin openwrt/files/etc/rc.button openwrt/package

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
BUILD_32MB_VAL="$(printf '%s' "${BUILD_32MB:-false}" | tr -d '"')"
NIGHT_MODE_VAL="$(printf '%s' "${NIGHT_MODE:-false}" | tr -d '"')"
CUSTOM_BUTTONS_VAL="$(printf '%s' "${CUSTOM_BUTTONS:-false}" | tr -d '"')"

# Скрипт управления светодиодами (сохраняет brightness и trigger, затем гасит или восстанавливает)
if [ "$NIGHT_MODE_VAL" = "true" ]; then
  cat << 'EOF' > openwrt/files/usr/bin/led-night.sh
#!/bin/sh

STATE_FILE="/tmp/leds-state"
LEDS="blue:status blue:wlan mt76-phy0 mt76-phy1 red:status"

get_trig() {
    tr ' ' '\n' < "$1/trigger" 2>/dev/null | sed -n 's/^\[\(.*\)\]$/\1/p'
}

led_off() {
    [ -s "$STATE_FILE" ] && return 0
    : > "$STATE_FILE"
    for name in $LEDS; do
        p="/sys/class/leds/$name"
        [ -d "$p" ] || continue
        cur="$(cat "$p/brightness" 2>/dev/null || echo 0)"
        trig="$(get_trig "$p")"
        printf "%s|%s|%s\n" "$name" "$cur" "$trig" >> "$STATE_FILE"
        echo none > "$p/trigger" 2>/dev/null || true
        echo 0 > "$p/brightness" 2>/dev/null || true
    done
    logger -t led-night "Night mode ON: LEDs saved and turned off"
}

led_on() {
    if [ -f "$STATE_FILE" ]; then
        while IFS='|' read -r name cur trig; do
            p="/sys/class/leds/$name"
            [ -d "$p" ] || continue
            [ -n "$trig" ] && echo "$trig" > "$p/trigger" 2>/dev/null || true
            echo "${cur:-0}" > "$p/brightness" 2>/dev/null || true
        done < "$STATE_FILE"
        rm -f "$STATE_FILE"
        logger -t led-night "Night mode OFF: LEDs restored"
    else
        for name in blue:status blue:wlan; do
            p="/sys/class/leds/$name"
            [ -d "$p" ] || continue
            echo 1 > "$p/brightness" 2>/dev/null || true
        done
        logger -t led-night "Night mode OFF: default LEDs enabled"
    fi
}

case "${1:-toggle}" in
    off) led_off ;;
    on)  led_on ;;
    toggle)
        if [ -s "$STATE_FILE" ]; then
            led_on
        else
            led_off
        fi
        ;;
    *)
        echo "Usage: $0 {off|on|toggle}"
        exit 1
        ;;
esac
EOF
  chmod +x openwrt/files/usr/bin/led-night.sh
else
  rm -f openwrt/files/usr/bin/led-night.sh
fi

# Скрипты кнопок (BTN_0 = touch, BTN_1 = turbo)
if [ "$CUSTOM_BUTTONS_VAL" = "true" ]; then
  # Кнопка touch (BTN_0): короткое нажатие -> led-night.sh toggle (если NIGHT_MODE включён),
  # удержание >= 5 сек -> перезагрузка роутера
  cat << 'EOF' > openwrt/files/etc/rc.button/BTN_0
#!/bin/sh

[ "$ACTION" = "released" ] || exit 0

SEEN="${SEEN:-0}"

if [ "$SEEN" -ge 5 ]; then
    logger -t button-touch "Long press (${SEEN}s): rebooting"
    sync
    reboot
else
    if [ -x /usr/bin/led-night.sh ]; then
        /usr/bin/led-night.sh toggle
    else
        logger -t button-touch "led-night.sh not found (NIGHT_MODE disabled), ignoring short press"
    fi
fi

exit 0
EOF
  chmod +x openwrt/files/etc/rc.button/BTN_0

  # Кнопка turbo (BTN_1): включение/выключение адаптеров AmneziaWG (определяются автоматически по proto='amneziawg')
  cat << 'EOF' > openwrt/files/etc/rc.button/BTN_1
#!/bin/sh

[ "$ACTION" = "released" ] || exit 0

IFACES="$(uci show network 2>/dev/null | sed -n "s/^network\.\([^.]*\)\.proto='amneziawg'$/\1/p")"

if [ -z "$IFACES" ]; then
    logger -t button-turbo "No AmneziaWG interfaces found"
    exit 0
fi

for iface in $IFACES; do
    UP="$(ifstatus "$iface" 2>/dev/null | jsonfilter -e '@.up' 2>/dev/null || echo false)"
    if [ "$UP" = "true" ]; then
        ifdown "$iface"
        logger -t button-turbo "AmneziaWG interface '$iface' turned OFF"
    else
        ifup "$iface"
        logger -t button-turbo "AmneziaWG interface '$iface' turned ON"
    fi
done

exit 0
EOF
  chmod +x openwrt/files/etc/rc.button/BTN_1
else
  rm -f openwrt/files/etc/rc.button/BTN_0 openwrt/files/etc/rc.button/BTN_1
fi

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
BUILD_32MB='${BUILD_32MB_VAL}'
NIGHT_MODE='${NIGHT_MODE_VAL}'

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

# 8. Расписание LED: только в 22:00 выкл и в 07:00 вкл (без запуска при старте)
if [ -x /usr/bin/led-night.sh ]; then
  mkdir -p /etc/crontabs
  touch /etc/crontabs/root
  sed -i '/\/usr\/bin\/led-night\.sh/d' /etc/crontabs/root
  printf "0 22 * * * /usr/bin/led-night.sh off\n0 7 * * * /usr/bin/led-night.sh on\n" >> /etc/crontabs/root
  /etc/init.d/cron enable >/dev/null 2>&1 || true
  /etc/init.d/cron restart >/dev/null 2>&1 || true
fi

exit 0
EOF

chmod +x openwrt/files/etc/uci-defaults/98-custom-settings
