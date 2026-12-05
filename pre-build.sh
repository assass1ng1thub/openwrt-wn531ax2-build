#!/bin/bash
source variables.env

mkdir -p openwrt/files/etc/uci-defaults
cat << EOF > openwrt/files/etc/uci-defaults/98-custom-settings
uci set network.lan.ipaddr='${LAN_IP}'
uci set network.lan.netmask='${LAN_NETMASK}'
uci set system.@system[0].hostname='${HOSTNAME}'
uci set system.@system[0].timezone='${TIMEZONE}'
uci set system.@system[0].zonename='${ZONENAME}'
uci commit
exit 0
EOF
chmod +x openwrt/files/etc/uci-defaults/98-custom-settings
