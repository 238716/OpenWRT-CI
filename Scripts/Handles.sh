#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

FEEDS_PATH="./feeds"
PACKAGE_PATH="./package"

#修补命令统一入口：FIX <名称> <守卫目录> <命令...>
#守卫目录不存在时直接跳过，保证在 bash -e 下不中断
FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	[ -d "$GUARD" ] || [ -f "$GUARD" ] || return 0

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

#关闭GnuTLS的TPM2自动探测，避免引入未声明的TSS2依赖
GNUTLS_FILE="$FEEDS_PATH/packages/libs/gnutls/Makefile"
FIX "gnutls" "$GNUTLS_FILE" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_FILE"

#修改argon主题字体和颜色
ARGON_FILE="$PACKAGE_PATH/luci-theme-argon/luci-app-argon-config/root/etc/config/argon"
FIX "theme-argon" "$ARGON_FILE" sed -i "s/primary '.*'/primary '#31a1a1'/g; s/'0.2'/'0.5'/g; s/'none'/'bing'/g; s/'600'/'normal'/g" "$ARGON_FILE"

#修改aurora菜单式样
AURORA_PATH="$PACKAGE_PATH/luci-app-aurora-config/root/usr/share/aurora"
FIX "theme-aurora" "$AURORA_PATH" find "$AURORA_PATH" -type f -name '*.template' -exec sed -i \
	"s/nav_type '.*'/nav_type 'dropdown'/g; s/struct_radius_base '.*'/struct_radius_base '0.125rem'/g" {} +

#修改natmapt菜单位置
NATMAPT_FILE="$PACKAGE_PATH/luci-app-natmapt/root/usr/share/luci/menu.d/luci-app-natmap.json"
FIX "natmapt" "$NATMAPT_FILE" sed -i "s/network/services/g" "$NATMAPT_FILE"
#状态页概览显示 CPU 频率
CPUFREQ_INC="$FEEDS_PATH/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/15_cpufreq.js"
CPUFREQ_ACL="$FEEDS_PATH/luci/modules/luci-mod-status/root/usr/share/rpcd/acl.d/luci-cpufreq-status.json"
mkdir -p "$(dirname "$CPUFREQ_INC")" "$(dirname "$CPUFREQ_ACL")"

cat > "$CPUFREQ_INC" <<'EOF'
'use strict';
'require baseclass';
'require fs';

var FREQ_PATHS = [
	'/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq',
	'/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq'
];

var mhzCache = { value: 0, at: 0 };

function readSysfsFreq() {
	return Promise.all(FREQ_PATHS.map(function(p) {
		return L.resolveDefault(fs.read(p), '');
	})).then(function(res) {
		for (var i = 0; i < res.length; i++) {
			var v = String(res[i] || '').trim();

			if (/^[0-9]+$/.test(v))
				return parseInt(v, 10);
		}

		return null;
	});
}

function readMhzFreq() {
	if (mhzCache.value && (Date.now() - mhzCache.at) < 20000)
		return Promise.resolve(mhzCache.value);

	return L.resolveDefault(fs.exec('/usr/sbin/mhz', [ '-c' ]), null).then(function(out) {
		var m = out && out.stdout ? String(out.stdout).match(/([0-9]+(?:\.[0-9]+)?)/) : null;
		var v = m ? parseFloat(m[1]) : 0;

		if (v > 0) {
			mhzCache.value = v;
			mhzCache.at = Date.now();
		}

		return v;
	});
}

function formatFreq(mhz) {
	return (mhz >= 1000) ? (mhz / 1000).toFixed(2) + ' GHz' : Math.round(mhz) + ' MHz';
}

return baseclass.extend({
	title: 'CPU 频率',

	load: function() {
		return readSysfsFreq().then(function(khz) {
			if (khz != null)
				return { mhz: khz / 1000 };

			return readMhzFreq().then(function(mhz) {
				return mhz > 0 ? { mhz: mhz, measured: true } : {};
			});
		});
	},

	render: function(res) {
		var text;

		if (res && res.mhz)
			text = formatFreq(res.mhz) + (res.measured ? '（mhz 实测）' : '');
		else
			text = '不支持（无 cpufreq，且 mhz 不可用）';

		return E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, [ '当前频率' ]),
				E('td', { 'class': 'td left' }, [ text ])
			])
		]);
	}
});
EOF

cat > "$CPUFREQ_ACL" <<'EOF'
{
	"luci-cpufreq-status": {
		"description": "Grant read access to CPU frequency sysfs entries and mhz utility",
		"read": {
			"file": {
				"/sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq": [ "read" ],
				"/sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq": [ "read" ],
				"/usr/sbin/mhz": [ "exec" ]
			},
			"ubus": {
				"file": [ "read", "exec" ]
			}
		}
	}
}
EOF

#移除系统菜单里的“插件”页（luci-mod-system 自带，只删菜单入口和页面文件）
PLUGINS_MENU="$FEEDS_PATH/luci/modules/luci-mod-system/root/usr/share/luci/menu.d/luci-mod-system.json"
FIX "plugins-menu" "$PLUGINS_MENU" bash -c 'jq "del(.[\"admin/system/plugins\"])" "$1" > "$1.new" && mv "$1.new" "$1"' _ "$PLUGINS_MENU"

PLUGINS_VIEW="$FEEDS_PATH/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/plugins.js"
FIX "plugins-view" "$PLUGINS_VIEW" rm -f "$PLUGINS_VIEW"

#修复 HomeProxy 页面报 hosts.getIPHints is not a function（新版 LuCI 的 network.getHostHints() 直接返回 Hosts 实例，不能再取 .hosts）
HP_CLIENT=$(find "$PACKAGE_PATH" "$FEEDS_PATH" -path '*luci-app-homeproxy*' -name 'client.js' -print -quit 2>/dev/null)
FIX "homeproxy-hosts" "$HP_CLIENT" sed -i 's/hosts = data\[2\]?\.hosts;/hosts = data[2];/' "$HP_CLIENT"
