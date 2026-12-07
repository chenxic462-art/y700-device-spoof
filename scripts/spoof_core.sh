#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Y700 Device Spoof - 双模式机型伪装与上游机型库同步核心
# 上游机型库来源：Seyud/device_faker_config (MIT) / 伪装思路致谢：Seyud/device_faker (GPL-3.0)

ORIG_PROPS=$DATA/orig_props.env
SPOOF_STATE=$DATA/spoof.env
ACTIVE_PROPS=$DATA/active_props.env
WATCH_PID_FILE=$DATA/watch.pid
LAUNCH_GRACE=$DATA/launch.until
UPSTREAM_TOML=$DATA/upstream_templates.toml
UPSTREAM_META=$DATA/upstream_meta.env

RESETPROP=
for tool in /data/adb/ksu/bin/resetprop /data/adb/ap/bin/resetprop /data/adb/magisk/resetprop; do
    if [ -x "$tool" ]; then
        RESETPROP=$tool
        break
    fi
done
[ -n "$RESETPROP" ] || RESETPROP=$(command -v resetprop 2>/dev/null || true)

has_zygisk() {
    [ -f "$MODDIR/zygisk/arm64-v8a.so" ] || return 1
    for implementation in /data/adb/modules/zygisksu /data/adb/modules/rezygisk; do
        if [ -d "$implementation" ] && [ ! -e "$implementation/disable" ] && [ ! -e "$implementation/remove" ]; then
            return 0
        fi
    done
    if command -v magisk >/dev/null 2>&1; then
        case "$(magisk --sqlite "SELECT value FROM settings WHERE key='zygisk';" 2>/dev/null)" in
            'value=1'|1) return 0 ;;
            'value=0'|0) return 1 ;;
        esac
    fi
    [ -e /data/adb/magisk/zygisk ]
}

stored_spoof_mode() {
    stored_mode=$(record_get "$SPOOF_STATE" MODE)
    case "$stored_mode" in
        lite|full) printf '%s' "$stored_mode" ;;
        '') if [ "$1" = 1 ]; then printf full; else printf lite; fi ;;
        *) printf lite ;;
    esac
}

load_profile() {
    case "$PROFILE" in
        custom|upstream) return 0 ;;
    esac
    DEVICE= PRODUCT= MARKETNAME= TEMPLATE_ID= TEMPLATE_NAME= TEMPLATE_AUTHOR=
    case "$PROFILE" in
        oneplus_15) set -- OnePlus OnePlus PLK110 OP60FFL1 PLK110 'OnePlus 15' ;;
        iqoo_15_ultra) set -- vivo vivo V2546A V2546A V2546A 'VIVO iQOO 15 Ultra' ;;
        redmagic_11_pro) set -- Nubia REDMAGIC NX809J 'REDMAGIC 11 PRO' NX809J 'REDMAGIC 11 Pro' ;;
        oneplus_13) set -- OnePlus OnePlus PJZ110 OP5D0DL1 PJZ110 'OnePlus 13' ;;
        iqoo_13) set -- vivo vivo V2408A V2408A V2408A 'VIVO IQOO 13' ;;
        oneplus_pad_2_pro) set -- OnePlus OnePlus OPD2413 OP615EL1 OPD2413 'OnePlus Pad 2 Pro' ;;
    esac
    MANUFACTURER=$1 BRAND=$2 MODEL=$3 DEVICE=$4 PRODUCT=$5 MARKETNAME=$6
}

load_spoof() {
    ENABLED=$(setting "$SPOOF_STATE" ENABLED enable 0)
    MODE=$(stored_spoof_mode "$ENABLED")
    PROFILE=$(setting "$SPOOF_STATE" PROFILE profile oneplus_15)
    SCOPE=$(setting "$SPOOF_STATE" SCOPE scope game)
    KEEP_TABLET=$(setting "$SPOOF_STATE" KEEP_TABLET keep-tablet 1)
    FULL_FIELDS=$(setting "$SPOOF_STATE" FULL_FIELDS full-fields 0)
    DEVICE= PRODUCT= MARKETNAME= TEMPLATE_ID= TEMPLATE_NAME= TEMPLATE_AUTHOR=
    if [ "$PROFILE" = custom ] || [ "$PROFILE" = upstream ]; then
        MANUFACTURER=$(setting "$SPOOF_STATE" MANUFACTURER manufacturer '')
        BRAND=$(setting "$SPOOF_STATE" BRAND brand '')
        MODEL=$(setting "$SPOOF_STATE" MODEL model '')
        DEVICE=$(setting "$SPOOF_STATE" DEVICE device '')
        PRODUCT=$(setting "$SPOOF_STATE" PRODUCT product '')
        MARKETNAME=$(setting "$SPOOF_STATE" MARKETNAME marketname '')
        TEMPLATE_ID=$(setting "$SPOOF_STATE" TEMPLATE_ID template-id '')
        TEMPLATE_NAME=$(setting "$SPOOF_STATE" TEMPLATE_NAME template-name '')
        TEMPLATE_AUTHOR=$(setting "$SPOOF_STATE" TEMPLATE_AUTHOR template-author '')
    fi
    load_profile
}

spoof_active() {
    [ "$ENABLED" = 1 ] || return 1
    [ "$MODE" = lite ] || { [ -n "$MODEL" ] && [ "$1" = "$MODEL" ]; }
}

spoof_json() {
    printf '{"enabled":%s,"active":%s,"mode":%s,"profile":%s,"manufacturer":%s,"brand":%s,"model":%s,"device":%s,"product":%s,"marketname":%s,"templateId":%s,"templateName":%s,"templateAuthor":%s,"scope":%s,"keepTablet":%s,"fullFields":%s}' \
        "$(bool is_one "$ENABLED")" "$(bool spoof_active "$1")" "$(json_string "$MODE")" "$(json_string "$PROFILE")" \
        "$(json_string "$MANUFACTURER")" "$(json_string "$BRAND")" "$(json_string "$MODEL")" \
        "$(json_string "$DEVICE")" "$(json_string "$PRODUCT")" "$(json_string "$MARKETNAME")" \
        "$(json_string "$TEMPLATE_ID")" "$(json_string "$TEMPLATE_NAME")" "$(json_string "$TEMPLATE_AUTHOR")" \
        "$(json_string "$SCOPE")" "$KEEP_TABLET" "$FULL_FIELDS"
}

publish_spoof() {
    printf 'ENABLED=%s\nMODE=%s\nPROFILE=%s\nMANUFACTURER=%s\nBRAND=%s\nMODEL=%s\nDEVICE=%s\nPRODUCT=%s\nMARKETNAME=%s\nTEMPLATE_ID=%s\nTEMPLATE_NAME=%s\nTEMPLATE_AUTHOR=%s\nSCOPE=%s\nKEEP_TABLET=%s\nFULL_FIELDS=%s\n' \
        "$ENABLED" "$MODE" "$PROFILE" "$MANUFACTURER" "$BRAND" "$MODEL" "$DEVICE" "$PRODUCT" \
        "$MARKETNAME" "$TEMPLATE_ID" "$TEMPLATE_NAME" "$TEMPLATE_AUTHOR" \
        "$SCOPE" "$KEEP_TABLET" "$FULL_FIELDS" > "$WORK/spoof" &&
        write_target spoof_state "$WORK/spoof" "$SPOOF_STATE" 0:0 0600 ||
        fail '无法保存机型伪装设置。'
}

fetch_upstream_url() {
    url=$1
    dest=$2
    CURL_BIN=
    for tool in /system/bin/curl /data/adb/ksu/bin/curl /data/adb/ap/bin/curl /data/adb/magisk/curl; do
        if [ -x "$tool" ]; then CURL_BIN=$tool; break; fi
    done
    [ -n "$CURL_BIN" ] || CURL_BIN=$(command -v curl 2>/dev/null || true)
    if [ -n "$CURL_BIN" ]; then
        "$CURL_BIN" -fsSL --connect-timeout 10 --max-time 25 -A 'y700-device-spoof/1.0' -o "$dest" "$url" >/dev/null 2>&1
        return $?
    fi
    bb wget -q -T 20 -O "$dest" "$url" >/dev/null 2>&1
}

sync_upstream_templates() {
    start_work
    UPSTREAM_SOURCE=
    UPSTREAM_COUNT=0
    UPSTREAM_BYTES=0
    UPSTREAM_UPDATED=$(bb date +%s 2>/dev/null || printf '0')
    for pair in \
        'gitee|https://gitee.com/Seyud/device_faker_config_mirror/raw/main/dist/templates.toml' \
        'jsdelivr|https://cdn.jsdelivr.net/gh/Seyud/device_faker_config@main/dist/templates.toml' \
        'github|https://raw.githubusercontent.com/Seyud/device_faker_config/main/dist/templates.toml'; do
        mirror=${pair%%|*}
        url=${pair#*|}
        bb rm -f "$WORK/upstream.toml"
        if fetch_upstream_url "$url" "$WORK/upstream.toml" && [ -s "$WORK/upstream.toml" ]; then
            count=$(bb awk '/^\[templates\./ { c++ } END { print c + 0 }' "$WORK/upstream.toml")
            if [ "${count:-0}" -ge 1 ]; then
                UPSTREAM_SOURCE=$mirror
                UPSTREAM_COUNT=$count
                UPSTREAM_BYTES=$(bb wc -c < "$WORK/upstream.toml" | bb tr -d ' \r\n')
                break
            fi
        fi
    done
    [ -n "$UPSTREAM_SOURCE" ] || fail '同步上游机型库失败，请检查网络或直接通过界面同步。'
    write_target upstream_toml "$WORK/upstream.toml" "$UPSTREAM_TOML" 0:0 0600 ||
        fail '无法保存上游机型库缓存。'
    printf 'SOURCE=%s\nUPDATED_AT=%s\nCOUNT=%s\nBYTES=%s\n' \
        "$UPSTREAM_SOURCE" "$UPSTREAM_UPDATED" "$UPSTREAM_COUNT" "$UPSTREAM_BYTES" > "$WORK/upstream.meta" &&
        write_target upstream_meta "$WORK/upstream.meta" "$UPSTREAM_META" 0:0 0600 ||
        fail '无法保存上游机型库元信息。'
    MESSAGE="已同步上游机型库（${UPSTREAM_COUNT} 款）"
}

read_upstream_cache() {
    [ -f "$UPSTREAM_TOML" ] || return 0
    bb cat "$UPSTREAM_TOML"
}

game_running() {
    pidof "$PKG" >/dev/null 2>&1
}

# 无参 getprop 可区分原本不存在的属性和存在但为空的属性。
property_inventory() {
    getprop | bb awk '
        function eligible(key) {
            return key ~ /^ro[.]product[.]((odm|vendor|system|system_ext|product|bootimage|system_dlkm|vendor_dlkm|odm_dlkm)[.])?(manufacturer|brand|model|device|name)$/ ||
                key == "ro.build.product" || key == "ro.product.marketname" ||
                key == "ro.vendor.oplus.market.name" || key == "ro.build.characteristics"
        }
        /^\[[^]]+\]: \[.*\]$/ {
            p = index($0, "]: [")
            key = substr($0, 2, p - 2)
            if (eligible(key)) {
                print key "=" substr($0, p + 4, length($0) - p - 4)
                found++
            }
        }
        END { exit !found }
    '
}

write_property_list() (
    errors=0
    while IFS= read -r line; do
        prop=${line%%=*}
        value=${line#*=}
        if ! "$RESETPROP" -n "$prop" "$value" >/dev/null ||
            [ "$(getprop "$prop")" != "$value" ]; then
            errors=1
        fi
    done < "$1"
    return "$errors"
)

plan_properties() {
    prior=$ACTIVE_PROPS
    [ -f "$prior" ] || prior=/dev/null
    : > "$WORK/props.next" && : > "$WORK/props.undo" || return 1
    bb awk -v mode="$1" -v mfr="$MANUFACTURER" -v brand="$BRAND" -v model="$MODEL" \
        -v device="$DEVICE" -v product="$PRODUCT" -v market="$MARKETNAME" \
        -v keep="$KEEP_TABLET" -v full="$FULL_FIELDS" \
        -v next_file="$WORK/props.next" -v undo_file="$WORK/props.undo" '
        {
            eq = index($0, "=")
            key = substr($0, 1, eq - 1)
            value = substr($0, eq + 1)
        }
        FILENAME == ARGV[1] { current[key] = value; next }
        FILENAME == ARGV[2] { managed[key] = 1; next }
        key in current {
            wanted = value
            selected = 0
            if (mode == "apply") {
                if (key ~ /[.]manufacturer$/) { wanted = mfr; selected = 1 }
                else if (key ~ /[.]brand$/) { wanted = brand; selected = 1 }
                else if (key ~ /[.]model$/) { wanted = model; selected = 1 }
                else if (key == "ro.build.characteristics" && keep == 1) {
                    if (current[key] ~ /(^|[,[:space:]])tablet($|[,[:space:]])/) {
                        wanted = current[key]
                        selected = key in managed
                    } else { wanted = "tablet"; selected = 1 }
                } else if (full == 1) {
                    if (key ~ /^ro[.]product[.].*[.]device$/ || key == "ro.product.device") wanted = device
                    else if (key ~ /^ro[.]product[.].*[.]name$/ || key == "ro.product.name" || key == "ro.build.product") wanted = product
                    else if (key == "ro.product.marketname" || key == "ro.vendor.oplus.market.name") wanted = market
                    if (wanted != value && wanted != "") selected = 1
                    if (wanted == "") wanted = value
                }
            }
            if (selected) print key > next_file
            if ((selected || mode == "restore" || (key in managed)) && current[key] != wanted) {
                print key "=" current[key] > undo_file
                print key "=" wanted
            }
        }
    ' "$WORK/props.current" "$prior" "$ORIG_PROPS" > "$WORK/props.write"
}

read_property_snapshot() {
    property_inventory > "$WORK/props.current" || fail '无法读取已有的机型属性。'
    if [ ! -f "$ORIG_PROPS" ]; then
        atomic_write "$WORK/props.current" "$ORIG_PROPS" 0:0 0600 || fail '无法保存真机属性快照。'
    fi
}

reconcile_props() {
    mode=$1
    if [ "$mode" != apply ] && [ ! -f "$ORIG_PROPS" ]; then return 0; fi
    [ -n "$RESETPROP" ] || fail '当前 Root 环境缺少 resetprop。'
    start_work
    read_property_snapshot
    if [ "$mode" = apply ]; then
        [ -n "$MANUFACTURER" ] && [ -n "$BRAND" ] && [ -n "$MODEL" ] || fail '已保存的机型信息不完整。'
    fi
    plan_properties "$mode" || fail '无法准备机型属性。'
    if [ -s "$WORK/props.write" ]; then
        bb mv -f "$WORK/props.undo" "$WORK/props.before" || fail '无法记录本次机型变更前的值。'
        write_property_list "$WORK/props.write" || fail '部分机型属性写入或回读失败。'
    fi
    if [ -s "$WORK/props.next" ]; then
        write_target active_props "$WORK/props.next" "$ACTIVE_PROPS" 0:0 0600 || fail '无法保存机型联动状态。'
    else
        remove_target active_props "$ACTIVE_PROPS" || fail '无法清理机型联动状态。'
    fi
}

restore_native_spoof() {
    if [ -f "$ORIG_PROPS" ]; then
        reconcile_props restore
        remove_target original_props "$ORIG_PROPS" || fail '无法清理已还原的机型快照。'
    elif [ -f "$ACTIVE_PROPS" ]; then
        fail '检测到机型变更记录，但缺少真机快照。'
    fi
    remove_target launch_grace "$LAUNCH_GRACE" || fail '无法清理启动等待状态。'
}

apply_spoof() {
    if [ "$MODE" = lite ]; then
        has_zygisk || fail '未检测到可用的 Zygisk，请启用 ZygiskNext、ReZygisk 或切换为完整伪装。'
        start_work
        restore_native_spoof
        stop_watcher
        MESSAGE='已启用解锁高帧，重启目标应用生效'
    else
        [ -n "$RESETPROP" ] || fail '当前 Root 环境缺少 resetprop。'
        start_work
        remove_target launch_grace "$LAUNCH_GRACE" || fail '无法清理旧的启动等待状态。'
    fi
    ENABLED=1
    load_profile
    if [ "$MODE" = full ]; then
        if [ "$SCOPE" = global ] || game_running; then
            reconcile_props apply
            MESSAGE='机型属性已应用，重启目标应用同步 Java 机型。'
        else
            if [ -f "$ORIG_PROPS" ]; then
                reconcile_props idle
            else
                read_property_snapshot
            fi
            MESSAGE='联动守护已启用，等待目标应用启动。'
        fi
    fi
    publish_spoof
    if [ "$MODE" = full ] && [ "$SCOPE" = game ]; then ensure_watcher; fi
}

restore_spoof() {
    load_spoof
    start_work
    restore_native_spoof
    ENABLED=0
    publish_spoof
    stop_watcher
}

process_stamp() {
    case "$1" in ''|*[!0-9]*|0|1) return 1 ;; esac
    bb awk '{ sub(/^.*[)] /, ""); if (NF >= 20) print $20 }' "/proc/$1/stat" 2>/dev/null
}

watcher_pid() (
    [ -f "$WATCH_PID_FILE" ] && IFS=' ' read -r pid stamp recorded_boot < "$WATCH_PID_FILE" || return 1
    IFS= read -r current_boot < /proc/sys/kernel/random/boot_id || return 1
    [ "$recorded_boot" = "$current_boot" ] && [ -n "$stamp" ] && [ "$(process_stamp "$pid")" = "$stamp" ] && kill -0 "$pid" 2>/dev/null || return 1
    printf '%s' "$pid"
)

ensure_watcher() {
    watcher_pid >/dev/null && return 0
    IFS= read -r current_boot < /proc/sys/kernel/random/boot_id || fail '无法读取本次开机标识。'
    (
        trap '' HUP
        exec sh "$SPOOF_CLI" --watch
    ) 9>&- </dev/null >/dev/null 2>&1 &
    watch_child=$!
    watch_stamp=$(process_stamp "$watch_child")
    if [ -z "$watch_stamp" ] ||
        ! printf '%s %s %s\n' "$watch_child" "$watch_stamp" "$current_boot" > "$WORK/watch" ||
        ! atomic_write "$WORK/watch" "$WATCH_PID_FILE" 0:0 0600; then
        kill "$watch_child" 2>/dev/null
        fail '无法启动联动守护。'
    fi
}

stop_watcher() {
    watch_child=$(watcher_pid)
    if [ -n "$watch_child" ]; then
        kill "$watch_child" 2>/dev/null || ! watcher_pid >/dev/null ||
            fail '无法停止联动守护。'
    fi
    bb rm -f "$WATCH_PID_FILE" || fail '无法清理联动守护状态。'
}

uptime_seconds() (
    IFS=' ' read -r uptime _ < /proc/uptime || return 1
    seconds=${uptime%%.*}
    case "$seconds" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s' "$seconds"
)

launch_grace_active() (
    [ -f "$LAUNCH_GRACE" ] && IFS= read -r until_time < "$LAUNCH_GRACE" || return 1
    case "$until_time" in ''|*[!0-9]*) return 1 ;; esac
    now=$(uptime_seconds) || return 1
    [ "$now" -lt "$until_time" ] && [ "$((until_time - now))" -le 8 ]
)

watch_tick() {
    [ "$(watcher_pid)" = "$$" ] || return 3
    if [ "$(record_get "$SPOOF_STATE" ENABLED)" != 1 ] || [ "$(stored_spoof_mode 1)" != full ] ||
        [ "$(record_get "$SPOOF_STATE" SCOPE)" != game ]; then
        bb rm -f "$WATCH_PID_FILE"
        return 3
    fi
    if game_running; then
        if [ -f "$LAUNCH_GRACE" ]; then bb rm -f "$LAUNCH_GRACE"; fi
        if [ ! -f "$ACTIVE_PROPS" ]; then
            load_spoof
            reconcile_props apply
        fi
    elif [ -f "$ACTIVE_PROPS" ] && ! launch_grace_active; then
        load_spoof
        reconcile_props idle
    fi
    COMMITTED=1
}

watch_loop() {
    OUTPUT=silent
    while :; do
        with_write_lock watch_tick
        [ "$?" -ne 3 ] || return 0
        bb sleep 2
    done
}

sync_spoof() {
    load_spoof
    if [ "$ENABLED" != 1 ] || [ "$MODE" = lite ]; then
        stop_watcher
        return 0
    fi
    [ -n "$RESETPROP" ] || fail '当前 Root 环境缺少 resetprop。'
    if [ "$SCOPE" = global ]; then
        reconcile_props apply
    else
        start_work
        if game_running; then
            reconcile_props apply
        elif ! launch_grace_active; then
            reconcile_props idle
        fi
        ensure_watcher
    fi
    if [ -z "$(record_get "$SPOOF_STATE" MODE)" ]; then publish_spoof; fi
}
