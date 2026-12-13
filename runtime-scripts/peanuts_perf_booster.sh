#!/system/bin/sh
# ====================================================================
# Peanuts Native Dynamic Max Performance Booster (Game-Only, Unlocked)
# KernelSU Boot Service - Active ONLY while Peanuts :game is running
# Tuned for POCO Peridot (SM8635 / Vibranium 6.1.176)
# ====================================================================

# Detach into new session so Android init's SIGKILL on ksud services process group does not kill us
if [ "$1" != "--daemon" ]; then
    if command -v setsid >/dev/null 2>&1; then
        setsid /system/bin/sh "$0" --daemon </dev/null >/dev/null 2>&1 &
    else
        (/system/bin/sh "$0" --daemon </dev/null >/dev/null 2>&1 &) &
    fi
    exit 0
fi

# Escape Android init's per-service cgroup v2 (cgroup.kill) on boot
echo "$$" > /sys/fs/cgroup/cgroup.procs 2>/dev/null || true

PIDFILE="/dev/peanuts_perf_booster.pid"
ORIG_DIR="/dev/.peanuts_orig"

if [ -f "$PIDFILE" ]; then
    OLD_PID=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$OLD_PID" ] && [ -d "/proc/$OLD_PID" ] && [ "$OLD_PID" != "$$" ]; then
        exit 0
    fi
fi
echo "$$" > "$PIDFILE"

GAME_PKG="dev.nxnative.android.peanuts:game"
LAUNCHER_PKG="dev.nxnative.android.peanuts"
BOOSTED=0
OVERHEAT=0
THERMAL_PAUSED=0
COOLDOWN_UNTIL=0
COOLDOWN_SECS=60

# Write helpers
apply_lock() {
    [ ! -f "$2" ] && return 1
    chmod 644 "$2" 2>/dev/null
    echo "$1" > "$2" 2>/dev/null
    chmod 444 "$2" 2>/dev/null
}

apply_write() {
    [ ! -f "$2" ] && return 1
    chmod 644 "$2" 2>/dev/null
    echo "$1" > "$2" 2>/dev/null
}

which_maxfreq() {
    tr ' ' '\n' < "$1" 2>/dev/null | grep -v '^[[:space:]]*$' | sort -nr | head -n 1
}

# Save original sysfs/proc value once before boost
save_val() {
    path="$1"
    [ -r "$path" ] || return 0
    key=$(echo "$path" | tr '/' '_')
    [ -f "$ORIG_DIR/$key" ] && return 0
    cat "$path" > "$ORIG_DIR/$key" 2>/dev/null
}

save_bracket_val() {
    path="$1"
    [ -r "$path" ] || return 0
    key=$(echo "$path" | tr '/' '_')
    [ -f "$ORIG_DIR/$key" ] && return 0
    sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$path" > "$ORIG_DIR/$key" 2>/dev/null
}

restore_val() {
    path="$1"
    key=$(echo "$path" | tr '/' '_')
    [ -f "$ORIG_DIR/$key" ] || return 0
    val=$(cat "$ORIG_DIR/$key" 2>/dev/null)
    [ -n "$val" ] && apply_write "$val" "$path"
}

save_orig() {
    rm -rf "$ORIG_DIR"
    mkdir -p "$ORIG_DIR"

    # CPU
    save_val /sys/devices/system/cpu/cpufreq/boost
    for pol in policy0 policy3 policy7; do
        PDIR="/sys/devices/system/cpu/cpufreq/$pol"
        [ -d "$PDIR" ] || continue
        save_val "$PDIR/scaling_governor"
        save_val "$PDIR/scaling_min_freq"
        save_val "$PDIR/scaling_max_freq"
    done

    # Bus DCVS
    for comp in DDR LLCC L3; do
        base="/sys/devices/system/cpu/bus_dcvs/$comp"
        [ -d "$base" ] || continue
        save_val "$base/boost_freq"
        for sub in "$base"/*/min_freq; do
            [ -f "$sub" ] && save_val "$sub"
        done
    done

    # VM & Kernel sysctl
    for p in \
        /proc/sys/vm/max_map_count \
        /proc/sys/vm/swappiness \
        /proc/sys/vm/vfs_cache_pressure \
        /proc/sys/vm/page-cluster \
        /proc/sys/vm/stat_interval \
        /proc/sys/kernel/perf_cpu_time_max_percent \
        /proc/sys/kernel/sched_child_runs_first; do
        save_val "$p"
    done

    # THP
    save_bracket_val /sys/kernel/mm/transparent_hugepage/enabled
    save_bracket_val /sys/kernel/mm/transparent_hugepage/defrag

    # Storage queues
    for q in /sys/block/dm-*/queue/read_ahead_kb; do
        [ -f "$q" ] && save_val "$q"
    done
    for dir in /sys/block/sd*; do
        [ -d "$dir/queue" ] || continue
        save_val "$dir/queue/iostats"
        save_val "$dir/queue/nr_requests"
    done

    # GPU KGSL
    for f in throttling thermal_pwrlevel max_pwrlevel min_pwrlevel bus_split max_gpuclk idle_timer force_bus_on force_rail_on force_clk_on devfreq/min_freq devfreq/max_freq; do
        save_val "/sys/class/kgsl/kgsl-3d0/$f"
    done

    # UFS, GPU bus, WALT
    save_val /sys/devices/platform/soc/1d84000.ufshc/clkscale_enable
    save_val /sys/class/devfreq/1d84000.ufshc/min_freq
    save_val /sys/class/devfreq/kgsl-busmon/min_freq
    save_val /proc/sys/walt/sched_boost
}

cpu_hot() {
    for z in /sys/class/thermal/thermal_zone*; do
        case "$(cat "$z/type" 2>/dev/null)" in cpu-*)
            [ "$(cat "$z/temp" 2>/dev/null || echo 0)" -ge 85000 ] && return 0 ;;
        esac
    done
    return 1
}

get_batt_temp() {
    cat /sys/class/power_supply/battery/temp 2>/dev/null || echo 300
}

boost_procs() {
    for p in $(pidof "$GAME_PKG" 2>/dev/null) $(pidof "$LAUNCHER_PKG" 2>/dev/null); do
        renice -n -20 -p "$p" 2>/dev/null
        echo -1000 > "/proc/$p/oom_score_adj" 2>/dev/null
        echo "$p" > /dev/cpuset/top-app/cgroup.procs 2>/dev/null
    done
}

apply_boost() {
    # Save live original values before applying any tweak
    save_orig

    # 0. Pause mi_thermald so CPU & GPU (1100 MHz) stay unlocked
    if [ "$THERMAL_PAUSED" -eq 0 ]; then
        killall -STOP mi_thermald 2>/dev/null
        THERMAL_PAUSED=1
    fi

    # 1. Reset Xiaomi thermal_message cpu_limits & CPU/GPU cooling devices
    if [ -w /sys/class/thermal/thermal_message/cpu_limits ]; then
        echo "cpu0 2016000" > /sys/class/thermal/thermal_message/cpu_limits 2>/dev/null
        echo "cpu3 2803200" > /sys/class/thermal/thermal_message/cpu_limits 2>/dev/null
        echo "cpu7 3014400" > /sys/class/thermal/thermal_message/cpu_limits 2>/dev/null
    fi

    for c in /sys/class/thermal/cooling_device*; do
        [ -e "$c/type" ] || continue
        case "$(cat "$c/type" 2>/dev/null)" in
            *cpu*|*cluster*|*thermal-pause*|*gpu*)
                [ -w "$c/cur_state" ] && echo 0 > "$c/cur_state" 2>/dev/null
                ;;
        esac
    done

    # 2. CPU Unlocked Max Frequencies & Performance Governor (locked with chmod 444)
    apply_write 1 /sys/devices/system/cpu/cpufreq/boost
    for pol in policy0 policy3 policy7; do
        PDIR="/sys/devices/system/cpu/cpufreq/$pol"
        [ -d "$PDIR" ] || continue
        MAXF=$(awk '{print $NF}' "$PDIR/scaling_available_frequencies" 2>/dev/null)
        [ -z "$MAXF" ] && MAXF=$(cat "$PDIR/cpuinfo_max_freq" 2>/dev/null)
        apply_write performance "$PDIR/scaling_governor"
        apply_lock "$MAXF" "$PDIR/scaling_max_freq"
        apply_lock "$MAXF" "$PDIR/scaling_min_freq"
    done

    # 3. Bus DCVS (DDR / LLCC / L3) max boost & bwmon/memlat floor
    for comp in DDR LLCC L3; do
        base="/sys/devices/system/cpu/bus_dcvs/$comp"
        [ -f "$base/available_frequencies" ] || continue
        freq=$(which_maxfreq "$base/available_frequencies")
        [ -z "$freq" ] && continue
        apply_write "$freq" "$base/boost_freq"
        for sub in "$base"/*/min_freq; do
            [ -f "$sub" ] && apply_write "$freq" "$sub"
        done
    done

    # 4. Virtual Memory & Scheduler Tuning
    apply_write 2147483642 /proc/sys/vm/max_map_count
    apply_write 10 /proc/sys/vm/swappiness
    apply_write 50 /proc/sys/vm/vfs_cache_pressure
    apply_write 0 /proc/sys/vm/page-cluster
    apply_write 15 /proc/sys/vm/stat_interval
    apply_write 3 /proc/sys/kernel/perf_cpu_time_max_percent
    apply_write 1 /proc/sys/kernel/sched_child_runs_first

    # 5. Transparent Huge Pages
    apply_write always /sys/kernel/mm/transparent_hugepage/enabled
    apply_write defer /sys/kernel/mm/transparent_hugepage/defrag

    # 6. Storage Read-Ahead Cache & UFS Queue Latency
    for q in /sys/block/dm-*/queue/read_ahead_kb; do
        [ -f "$q" ] && apply_write 2048 "$q"
    done
    for dir in /sys/block/sd*; do
        [ -d "$dir/queue" ] || continue
        apply_write 0 "$dir/queue/iostats"
        apply_write 32 "$dir/queue/nr_requests"
    done

    # 7. Adreno GPU Unlocked Max Clock (1100 MHz) & KGSL Tuning
    if [ -d /sys/class/kgsl/kgsl-3d0 ]; then
        apply_write 0 /sys/class/kgsl/kgsl-3d0/throttling
        apply_write 0 /sys/class/kgsl/kgsl-3d0/thermal_pwrlevel
        apply_write 0 /sys/class/kgsl/kgsl-3d0/max_pwrlevel
        apply_write 0 /sys/class/kgsl/kgsl-3d0/min_pwrlevel
        apply_write 0 /sys/class/kgsl/kgsl-3d0/bus_split
        apply_write 1100000000 /sys/class/kgsl/kgsl-3d0/max_gpuclk
        apply_lock 1100000000 /sys/class/kgsl/kgsl-3d0/devfreq/max_freq
        apply_lock 1100000000 /sys/class/kgsl/kgsl-3d0/devfreq/min_freq
        apply_write 80 /sys/class/kgsl/kgsl-3d0/idle_timer
        apply_write 1 /sys/class/kgsl/kgsl-3d0/force_bus_on
        apply_write 1 /sys/class/kgsl/kgsl-3d0/force_rail_on
        apply_write 1 /sys/class/kgsl/kgsl-3d0/force_clk_on
        chmod 644 /sys/class/kgsl/kgsl-3d0/gpuclk /sys/class/kgsl/kgsl-3d0/clock_mhz /sys/class/kgsl/kgsl-3d0/devfreq/cur_freq 2>/dev/null
    fi

    # 7b. UFS clock lock, GPU bus min, WALT sched boost
    U=/sys/devices/platform/soc/1d84000.ufshc
    apply_write 0 "$U/clkscale_enable"
    apply_lock 403000000 /sys/class/devfreq/1d84000.ufshc/min_freq
    apply_lock 1100000000 /sys/class/devfreq/kgsl-busmon/min_freq
    apply_write 1 /proc/sys/walt/sched_boost

    # 8. Process Priority, OOM Protection & Cpuset (no app force-stop)
    boost_procs
}

apply_restore() {
    # 1. Restore CPU Governors & Frequencies from saved originals
    restore_val /sys/devices/system/cpu/cpufreq/boost
    for pol in policy0 policy3 policy7; do
        PDIR="/sys/devices/system/cpu/cpufreq/$pol"
        [ -d "$PDIR" ] || continue
        restore_val "$PDIR/scaling_governor"
        restore_val "$PDIR/scaling_min_freq"
        restore_val "$PDIR/scaling_max_freq"
    done

    # 2. Restore Bus DCVS (DDR / LLCC / L3)
    for comp in DDR LLCC L3; do
        base="/sys/devices/system/cpu/bus_dcvs/$comp"
        [ -d "$base" ] || continue
        restore_val "$base/boost_freq"
        for sub in "$base"/*/min_freq; do
            [ -f "$sub" ] && restore_val "$sub"
        done
    done

    # 3. Restore Virtual Memory & Scheduler
    for p in \
        /proc/sys/vm/max_map_count \
        /proc/sys/vm/swappiness \
        /proc/sys/vm/vfs_cache_pressure \
        /proc/sys/vm/page-cluster \
        /proc/sys/vm/stat_interval \
        /proc/sys/kernel/perf_cpu_time_max_percent \
        /proc/sys/kernel/sched_child_runs_first; do
        restore_val "$p"
    done

    # 4. Restore THP
    restore_val /sys/kernel/mm/transparent_hugepage/enabled
    restore_val /sys/kernel/mm/transparent_hugepage/defrag

    # 5. Restore Storage Read-Ahead & UFS Queue
    for q in /sys/block/dm-*/queue/read_ahead_kb; do
        [ -f "$q" ] && restore_val "$q"
    done
    for dir in /sys/block/sd*; do
        [ -d "$dir/queue" ] || continue
        restore_val "$dir/queue/iostats"
        restore_val "$dir/queue/nr_requests"
    done

    # 6. Restore GPU KGSL
    for f in devfreq/min_freq devfreq/max_freq max_gpuclk min_pwrlevel max_pwrlevel thermal_pwrlevel throttling bus_split idle_timer force_bus_on force_rail_on force_clk_on; do
        restore_val "/sys/class/kgsl/kgsl-3d0/$f"
    done

    # 6b. Restore UFS, GPU bus, WALT sched boost
    restore_val /sys/class/devfreq/1d84000.ufshc/min_freq
    restore_val /sys/devices/platform/soc/1d84000.ufshc/clkscale_enable
    restore_val /sys/class/devfreq/kgsl-busmon/min_freq
    restore_val /proc/sys/walt/sched_boost

    # 7. Resume mi_thermald
    if [ "$THERMAL_PAUSED" -eq 1 ]; then
        killall -CONT mi_thermald 2>/dev/null
        THERMAL_PAUSED=0
    fi
}

cleanup() {
    trap '' EXIT INT TERM HUP
    if [ "$BOOSTED" -eq 1 ]; then
        apply_restore
        BOOSTED=0
    elif [ "$THERMAL_PAUSED" -eq 1 ]; then
        killall -CONT mi_thermald 2>/dev/null
        THERMAL_PAUSED=0
    fi
    rm -rf "$ORIG_DIR" "$PIDFILE"
    exit 0
}
trap cleanup EXIT INT TERM HUP

# Main loop
while true; do
    if pidof "$GAME_PKG" >/dev/null 2>&1; then
        NOW=$(date +%s)
        TEMP=$(get_batt_temp)
        if [ "$TEMP" -ge 450 ] || cpu_hot; then
            OVERHEAT=1
            COOLDOWN_UNTIL=$((NOW + COOLDOWN_SECS))
            if [ "$BOOSTED" -eq 1 ]; then
                apply_restore
                BOOSTED=0
            fi
        elif [ "$OVERHEAT" -eq 1 ] && [ "$NOW" -lt "$COOLDOWN_UNTIL" ]; then
            :
        else
            OVERHEAT=0
            if [ "$BOOSTED" -eq 0 ]; then
                apply_boost
                BOOSTED=1
            else
                boost_procs
            fi
        fi
    else
        OVERHEAT=0
        if [ "$BOOSTED" -eq 1 ]; then
            apply_restore
            BOOSTED=0
        fi
    fi
    sleep 2
done
