#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Y700 Device Spoof - 独立 Android Root CLI 入口（纯机型伪装）

DATA=/data/adb/y700_device_spoof
PKG=com.tencent.tmgp.pubgmhd
WRITE_LOCK=/data/adb/.y700_device_spoof.lock
DIR_WRITE_LOCK=/dev/.y700_device_spoof.lock
WORK=
COMMITTED=0
LC_ALL=C
export LC_ALL

BUSYBOX=
for candidate in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$candidate" ]; then
        BUSYBOX=$candidate
        break
    fi
done
[ -n "${BUSYBOX:-}" ] || BUSYBOX=$(command -v busybox 2>/dev/null || true)

bb() {
    if [ -n "$BUSYBOX" ]; then
        "$BUSYBOX" "$@"
    else
        command "$@"
    fi
}

json_string() (
    export JSON_TEXT="$1"
    bb awk 'BEGIN {
        text = ENVIRON["JSON_TEXT"]
        for (i = 1; i < 32; i++) control[sprintf("%c", i)] = i
        printf "\""
        for (i = 1; i <= length(text); i++) {
            c = substr(text, i, 1)
            if (c == "\"" || c == "\\") printf "\\%s", c
            else if (c in control) printf "\\u%04x", control[c]
            else printf "%s", c
        }
        printf "\""
    }'
)

fail() {
    if [ "${OUTPUT:-json}" = json ]; then
        printf '{"ok":false,"error":%s}\n' "$(json_string "$1")"
    elif [ "$OUTPUT" != silent ]; then
        printf '%s\n' "$1" >&2
    fi
    exit 1
}

bool() { if "$@"; then printf true; else printf false; fi; }
is_one() { [ "$1" = 1 ]; }
regular_or_missing() { [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; }; }

valid_custom() {
    case "$1" in
        ''|*[!A-Za-z0-9._,+\(\)\ -]*) return 1 ;;
    esac
    [ "${#1}" -le 48 ] || return 1
    CUSTOM_VALUE=${1#"${1%%[! ]*}"}
    CUSTOM_VALUE=${CUSTOM_VALUE%"${CUSTOM_VALUE##*[! ]}"}
    case "$CUSTOM_VALUE" in ''|'-'*) return 1 ;; esac
}

valid_template_id() {
    case "$1" in
        ''|*[!A-Za-z0-9._,+\(\)\ -]*) return 1 ;;
    esac
    [ "${#1}" -le 64 ] || return 1
    CUSTOM_VALUE=${1#"${1%%[! ]*}"}
    CUSTOM_VALUE=${CUSTOM_VALUE%"${CUSTOM_VALUE##*[! ]}"}
    case "$CUSTOM_VALUE" in ''|'-'*) return 1 ;; esac
}

valid_label() {
    [ -n "$1" ] || return 1
    [ "${#1}" -le 96 ] || return 1
    CUSTOM_VALUE=$(LABEL_TEXT="$1" bb awk 'BEGIN {
        text = ENVIRON["LABEL_TEXT"]
        sub(/^[ ]+/, "", text)
        sub(/[ ]+$/, "", text)
        if (text == "" || length(text) > 96) exit 1
        for (i = 1; i < 32; i++) control[sprintf("%c", i)] = 1
        control[sprintf("%c", 127)] = 1
        for (i = 1; i <= length(text); i++) {
            if (substr(text, i, 1) in control) exit 1
        }
        printf "%s", text
    }') || return 1
    [ -n "$CUSTOM_VALUE" ]
}

valid() {
    case "$1:$2" in
        enable:0|enable:1|keep-tablet:0|keep-tablet:1|full-fields:0|full-fields:1) ;;
        mode:lite|mode:full|scope:game|scope:global) ;;
        profile:oneplus_15|profile:iqoo_15_ultra|profile:redmagic_11_pro|profile:oneplus_13|profile:iqoo_13|profile:oneplus_pad_2_pro|profile:custom|profile:upstream) ;;
        manufacturer:*|brand:*|model:*|device:*|product:*) valid_custom "$2" ;;
        template-id:*) valid_template_id "$2" ;;
        marketname:*|template-name:*|template-author:*) valid_label "$2" ;;
        *) return 1 ;;
    esac
}

record_get() {
    [ -f "$1" ] || return 0
    bb awk -v key="$2" 'index($0, key "=") == 1 { print substr($0, length(key) + 2); exit }' "$1"
}

setting() {
    stored=$(record_get "$1" "$2")
    if valid "$3" "$stored"; then printf '%s' "$stored"; else printf '%s' "$4"; fi
}

lock_busy() {
    [ "${OUTPUT:-json}" != silent ] || exit 75
    fail '另一个机型伪装操作正在运行，请稍后重试。'
}

with_write_lock() (
    umask 077
    trap cleanup EXIT
    trap 'fail "操作已中断。"' HUP INT TERM
    flock_command=
    if [ -n "$BUSYBOX" ] && "$BUSYBOX" --list | bb grep -qx flock; then
        flock_command=$BUSYBOX
    elif command -v flock >/dev/null 2>&1; then
        flock_command=flock
    fi
    if [ -n "$flock_command" ]; then
        if ! ( : >> "$WRITE_LOCK" ); then fail '无法打开写入锁。'; fi
        exec 9>>"$WRITE_LOCK"
        if [ "$flock_command" = flock ]; then flock -n 9 || lock_busy
        else "$flock_command" flock -n 9 || lock_busy
        fi
    else
        bb mkdir "$DIR_WRITE_LOCK" 2>/dev/null || lock_busy
        DIR_LOCK=1
    fi
    "$@"
)

start_work() {
    [ -z "$WORK" ] || return 0
    bb mkdir -p -m 0755 "$DATA" || fail '无法创建数据目录。'
    WORK=$(bb mktemp -d "$DATA/.work.XXXXXX") || fail '无法创建暂存目录。'
    : > "$WORK/journal" || fail '无法创建变更记录。'
}

atomic_write() (
    destination=$2
    regular_or_missing "$destination" || return 1
    tmp=$(bb mktemp "${destination%/*}/.spoof.XXXXXX") || return 1
    trap 'bb rm -f "$tmp"' EXIT
    normalized_mode=${4#0}
    bb cp "$1" "$tmp" && bb chown "$3" "$tmp" && bb chmod "$4" "$tmp" &&
        [ "$(bb stat -c '%u:%g:%a' "$tmp")" = "$3:$normalized_mode" ] &&
        bb mv -f "$tmp" "$destination"
)

record_before() {
    entry=$1 target=$2
    bb mkdir -p "$WORK/before" || return 1
    if [ -f "$target" ]; then
        bb cp -p "$target" "$WORK/before/$entry" || return 1
    fi
    printf '%s|%s\n' "$entry" "$target" >> "$WORK/journal"
}

write_target() {
    record_before "$1" "$3" && atomic_write "$2" "$3" "$4" "$5"
}

remove_target() {
    [ -e "$2" ] || return 0
    record_before "$1" "$2" && bb rm -f "$2"
}

cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    rollback_failed=0
    if [ -n "$WORK" ] && [ -d "$WORK" ]; then
        if [ "$COMMITTED" -ne 1 ]; then
            if [ -f "$WORK/props.before" ]; then
                write_property_list "$WORK/props.before" || rollback_failed=1
            fi
            while IFS='|' read -r entry target; do
                if [ -f "$WORK/before/$entry" ]; then
                    saved_mode=$(bb stat -c '%a' "$WORK/before/$entry") &&
                        saved_owner=$(bb stat -c '%u:%g' "$WORK/before/$entry") &&
                        atomic_write "$WORK/before/$entry" "$target" "$saved_owner" "$saved_mode" ||
                        rollback_failed=1
                else
                    bb rm -f "$target" || rollback_failed=1
                fi
            done < "$WORK/journal"
        fi
        if [ "$rollback_failed" -eq 0 ]; then
            bb rm -rf "$WORK"
        fi
    fi
    if [ "${DIR_LOCK:-0}" = 1 ]; then bb rmdir "$DIR_WRITE_LOCK"; fi
    exit "$result"
}

parse_args() {
    MODE= PROFILE= SCOPE= KEEP_TABLET= FULL_FIELDS=
    MANUFACTURER= BRAND= MODEL= DEVICE= PRODUCT= MARKETNAME=
    TEMPLATE_ID= TEMPLATE_NAME= TEMPLATE_AUTHOR=
    case "$SUBCMD" in
        status|spoof-restore|spoof-upstream-sync|spoof-upstream-cache|--watch|--boot-sync) allowed=' ' ;;
        spoof-apply) allowed=' mode profile scope keep-tablet full-fields manufacturer brand model device product marketname template-id template-name template-author ' ;;
        *) fail '命令名称无效。' ;;
    esac
    seen=' '
    while [ "$#" -gt 0 ]; do
        [ "$#" -ge 2 ] || fail '参数缺少取值。'
        key=${1#--}
        case "$allowed" in
            *" $key "*) [ "$1" = "--$key" ] || fail '参数名称无效。' ;;
            *) fail '当前命令不支持此参数。' ;;
        esac
        case "$seen" in *" $key "*) fail '同一参数只能传入一次。' ;; esac
        valid "$key" "$2" || fail '参数取值超出允许范围。'
        seen="$seen$key "
        case "$key" in
            mode) MODE=$2 ;;
            profile) PROFILE=$2 ;;
            scope) SCOPE=$2 ;;
            keep-tablet) KEEP_TABLET=$2 ;;
            full-fields) FULL_FIELDS=$2 ;;
            manufacturer) MANUFACTURER=$CUSTOM_VALUE ;;
            brand) BRAND=$CUSTOM_VALUE ;;
            model) MODEL=$CUSTOM_VALUE ;;
            device) DEVICE=$CUSTOM_VALUE ;;
            product) PRODUCT=$CUSTOM_VALUE ;;
            marketname) MARKETNAME=$CUSTOM_VALUE ;;
            template-id) TEMPLATE_ID=$CUSTOM_VALUE ;;
            template-name) TEMPLATE_NAME=$CUSTOM_VALUE ;;
            template-author) TEMPLATE_AUTHOR=$CUSTOM_VALUE ;;
        esac
        shift 2
    done
    if [ "$SUBCMD" = spoof-apply ]; then
        [ -n "$MODE" ] && [ -n "$PROFILE" ] && [ -n "$SCOPE" ] && [ -n "$KEEP_TABLET" ] && [ -n "$FULL_FIELDS" ] ||
            fail '请指定伪装模式、机型、范围和两个机型开关。'
        if [ "$PROFILE" = custom ] || [ "$PROFILE" = upstream ]; then
            [ -n "$MANUFACTURER" ] && [ -n "$BRAND" ] && [ -n "$MODEL" ] ||
                fail '请填写完整的厂商、品牌与型号。'
        elif [ -n "$MANUFACTURER$BRAND$MODEL$DEVICE$PRODUCT$MARKETNAME$TEMPLATE_ID$TEMPLATE_NAME$TEMPLATE_AUTHOR" ]; then
            fail '厂商、品牌、型号与上游字段仅用于自定义或上游机型。'
        fi
    fi
}

status_json() {
    load_spoof
    current_model=$(getprop ro.product.model)
    real_model=$current_model
    if [ -f "$ORIG_PROPS" ] && bb grep -q '^ro[.]product[.]model=' "$ORIG_PROPS"; then
        real_model=$(record_get "$ORIG_PROPS" ro.product.model)
    fi
    printf '{"ok":true,"device":{"model":%s,"realModel":%s,"brand":%s,"characteristics":%s,"hasResetprop":%s,"hasZygisk":%s},"spoof":%s}\n' \
        "$(json_string "$current_model")" "$(json_string "$real_model")" \
        "$(json_string "$(getprop ro.product.brand)")" "$(json_string "$(getprop ro.build.characteristics)")" \
        "$(bool test -n "$RESETPROP")" "$(bool has_zygisk)" "$(spoof_json "$current_model")"
}

run_command() {
    case "$SUBCMD" in
        spoof-apply)
            apply_spoof
            COMMITTED=1
            if [ "$MODE" = lite ]; then
                printf '{"ok":true,"mode":"lite","profile":%s,"active":true,"message":%s}\n' \
                    "$(json_string "$PROFILE")" "$(json_string "$MESSAGE")"
            else
                printf '{"ok":true,"mode":"full","profile":%s,"scope":%s,"active":%s,"message":%s}\n' \
                    "$(json_string "$PROFILE")" "$(json_string "$SCOPE")" "$(bool spoof_active "$(getprop ro.product.model)")" "$(json_string "$MESSAGE")"
            fi
            ;;
        spoof-restore)
            restore_spoof
            COMMITTED=1
            printf '%s\n' '{"ok":true,"message":"已恢复真机型号"}'
            ;;
        spoof-upstream-sync)
            sync_upstream_templates
            COMMITTED=1
            printf '{"ok":true,"source":%s,"updatedAt":%s,"count":%s,"bytes":%s,"message":%s}\n' \
                "$(json_string "$UPSTREAM_SOURCE")" "$(json_string "$UPSTREAM_UPDATED")" \
                "$UPSTREAM_COUNT" "$UPSTREAM_BYTES" "$(json_string "$MESSAGE")"
            ;;
        --boot-sync)
            OUTPUT=silent
            sync_spoof
            COMMITTED=1
            ;;
    esac
}

MODDIR=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P) || fail '无法定位目录。'
SPOOF_CLI=$MODDIR/scripts/spoof_cli.sh
. "$MODDIR/scripts/spoof_core.sh"

SUBCMD=${1:-}
[ "$#" -eq 0 ] || shift
parse_args "$@"
case "$SUBCMD" in
    status) status_json ;;
    spoof-upstream-cache) read_upstream_cache ;;
    --watch) watch_loop ;;
    *)
        [ "$(bb id -u)" = 0 ] || fail '此操作需要 Root 权限。'
        with_write_lock run_command
        ;;
esac
