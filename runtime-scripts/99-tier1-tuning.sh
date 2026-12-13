#!/system/bin/sh
sleep 15
[ -f /sys/module/damon_reclaim/parameters/enabled ] && echo Y > /sys/module/damon_reclaim/parameters/enabled 2>/dev/null
sysctl -w net.core.default_qdisc=cake >/dev/null 2>&1
if ip link show wlan0 >/dev/null 2>&1; then
  tc qdisc replace dev wlan0 root cake besteffort 2>/dev/null || true
fi
