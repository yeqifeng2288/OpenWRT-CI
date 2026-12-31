#!/bin/sh

# 适用于 OpenWrt 的 BusyBox ash。使用 --flash 刷写已校验的固件。
set -u

REPO=yeqifeng2288/OpenWRT-CI
RELEASES_API=https://api.github.com/repos/$REPO/releases
RELEASE_DOWNLOAD=https://github.com/$REPO/releases/download
SOCKS_ADDRESS=127.0.0.1:1070
BACKUP_MOUNT=/mnt/mmcblk0p27
BACKUP_DEVICE=/dev/mmcblk0p27
BACKUP_DIR=$BACKUP_MOUNT/backup
RAM_DIR=/tmp/upgrade-proxy.lock
RAM_RESERVE_KIB=16384
STANDARD_PHYSICAL_KIB=1048576
STANDARD_MEMTOTAL_KIB=786432

log() {
    printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" >&2
}

die() {
    log "错误：$*"
    exit 1
}

select_connection() {
    local choice
    if [ -z "$connection" ] && [ -t 0 ]; then
        printf '请选择访问 GitHub 的方式\n  1. 直连（默认）\n  2. SOCKS5 代理（请先在 PassWall 开启 %s 的 SOCKS 服务）\n' "$SOCKS_ADDRESS" >&2
        while [ -z "$connection" ]; do
            printf '请输入 1 或 2，直接回车选择直连：' >&2
            IFS= read -r choice || die '未能读取网络连接方式。'
            case "$choice" in
                ''|1) connection=direct ;;
                2) connection=proxy ;;
                *) printf '请输入有效选项。\n' >&2 ;;
            esac
        done
    fi
    connection=${connection:-direct}
    if [ "$connection" = proxy ]; then
        connection_label='SOCKS5 代理'
        log "请确认 PassWall 已开启 SOCKS 服务，监听地址为 $SOCKS_ADDRESS。"
    else
        connection_label='直连'
    fi
    log "访问 GitHub 的方式为 $connection_label。"
}

github_curl() {
    if [ "$connection" = proxy ]; then
        curl -q --noproxy '' --proxy "socks5h://$SOCKS_ADDRESS" "$@"
    else
        curl -q --noproxy '*' "$@"
    fi
}

verify_image() {
    local actual_sha
    actual_sha=$(sha256sum "$1") || return 1
    [ "${actual_sha%% *}" = "$expected_sha" ]
}

list_firmware_candidates() {
    ucode -e '
        import { readfile } from "fs";

        let releases;
        try {
            releases = json(readfile(ARGV[0]));
        } catch (e) {
            warn("无法读取 GitHub 返回的 JSON。\n");
            exit(1);
        }
        let image_prefix = ARGV[1];
        let want_lite = ARGV[2] == "LITE";
        if (type(releases) != "array") {
            warn("GitHub 返回的内容不是发布列表。\n");
            exit(1);
        }

        for (let release in releases) {
            let tag = release.tag_name;
            if (release.draft || release.prerelease || type(tag) != "string" ||
                !match(tag, /^IPQ60XX-WIFI-YES-25-[A-Za-z0-9._-]+$/))
                continue;
            let lite = index(tag, "IPQ60XX-WIFI-YES-25-LITE-") == 0;
            if (tag == "IPQ60XX-WIFI-YES-25-LITE" || lite != want_lite)
                continue;

            let published = release.published_at;
            if (type(published) != "string" ||
                !match(published, /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$/) ||
                type(release.assets) != "array") {
                warn("版本 " + tag + " 的发布时间或附件列表无效。\n");
                exit(1);
            }

            let selected = null;
            let ambiguous = false;
            for (let asset in release.assets) {
                let name = asset.name;
                if (asset.state != "uploaded" || type(name) != "string" || index(name, image_prefix) != 0 ||
                    !match(substr(name, length(image_prefix)), /^(-[-A-Za-z0-9._]+)?\.bin$/))
                    continue;
                if (selected != null) {
                    ambiguous = true;
                    break;
                }
                selected = asset;
            }
            if (selected == null)
                continue;
            let digest = selected.digest;
            let sha = type(digest) == "string" && match(digest, /^sha256:[A-Fa-f0-9]{64}$/)
                ? lc(substr(digest, 7)) : "-";
            printf("%s %s %s %s\n", published, tag, ambiguous ? "-" : selected.name, sha);
        }
    ' "$1" "$2" "$3"
}

select_firmware() {
    local page=1 metadata headers candidates selection published release_tag
    metadata=$disk_work/releases.json
    headers=$disk_work/releases.headers
    candidates=$disk_work/candidates
    while :; do
        log "正在查询 GitHub 上的 $flavor_label 发布记录（第 $page 页）。"
        github_curl -fsSL --connect-timeout 20 --max-time 45 \
            -H 'Accept: application/vnd.github+json' -H 'Cache-Control: no-cache' \
            -D "$headers" -o "$metadata" \
            "$RELEASES_API?per_page=10&page=$page" 2>/dev/null || die "无法查询 GitHub 第 $page 页发布记录（$connection_label，curl 返回码 $?）。"
        list_firmware_candidates "$metadata" "$image_prefix" "$flavor" >> "$candidates" || die "无法解析 GitHub 第 $page 页发布记录。"
        grep -Eiq '^link:.*rel="next"' "$headers" || break
        page=$((page + 1))
    done

    selection=$(LC_ALL=C sort -r "$candidates" | head -n 1)
    [ -n "$selection" ] || die "找不到适用于机型 $board 的正式发布固件（$flavor_label sysupgrade）。"
    read -r published release_tag firmware_name expected_sha <<EOF
$selection
EOF
    [ "$firmware_name" != '-' ] || die "版本 $release_tag 中有多个 sysupgrade 固件匹配机型 $board。"
    [ "$expected_sha" != '-' ] || die "GitHub 发布记录中没有固件 $firmware_name 的有效 SHA-256。"
    download_url=$RELEASE_DOWNLOAD/$release_tag/$firmware_name
    log "已为机型 $board 选中版本 $release_tag（发布于 $published）。"
}

download_firmware() {
    local status_file=$disk_work/curl.status status_code
    # 用前台管道显示百分比，下载退出码单独保存。
    (
        github_curl -fL --progress-bar --connect-timeout 20 --max-time 1800 \
            --retry 2 --retry-delay 2 --retry-max-time 1800 --speed-limit 1024 --speed-time 60 \
            -o "$1" "$2" 2>&1
        printf '%s\n' "$?" > "$status_file"
    ) | (
        shown=
        carriage_return=$(printf '\r')
        newline='
'
        while IFS= read -r -d "$carriage_return" line || [ -n "$line" ]; do
            percent=${line##* }
            percent=${percent%"$newline"}
            case "$percent" in
                *[!0-9.%]*) ;;
                [0-9]*%) printf '\r下载进度：%s' "$percent"; shown=1 ;;
            esac
        done
        [ -z "$shown" ] || printf '\n'
    ) >&2

    [ -r "$status_file" ] && read -r status_code < "$status_file" || die '未能读取固件下载结果。'
    [ "$status_code" = 0 ] || die "固件下载失败（curl 返回码 $status_code）。"
}

read_physical_memory() {
    local tree node status address_bytes size_bytes bytes node_kib total_kib=0
    tree=/sys/firmware/devicetree/base
    [ -d "$tree" ] || tree=/proc/device-tree
    [ -d "$tree" ] || return 1

    case "$(hexdump -v -e '1/1 "%02x"' "$tree/#address-cells")" in
        00000001) address_bytes=4 ;;
        00000002) address_bytes=8 ;;
        *) return 1 ;;
    esac
    case "$(hexdump -v -e '1/1 "%02x"' "$tree/#size-cells")" in
        00000001) size_bytes=4 ;;
        00000002) size_bytes=8 ;;
        *) return 1 ;;
    esac

    # 设备树根节点下的内存范围按大端顺序记录地址和容量。
    for node in "$tree"/memory "$tree"/memory@*; do
        [ -r "$node/device_type" ] || continue
        [ "$(tr -d '\000' < "$node/device_type")" = memory ] || continue
        if [ -r "$node/status" ]; then
            status=$(tr -d '\000' < "$node/status") || return 1
            case "$status" in ok|okay) ;; *) continue ;; esac
        fi

        bytes=$(hexdump -v -e '1/1 "%u\n"' "$node/reg") || return 1
        node_kib=$(printf '%s\n' "$bytes" | awk -v address="$address_bytes" -v size="$size_bytes" '
            /^[0-9]+$/ {
                if (offset >= address) bank = bank * 256 + $1
                if (++offset == address + size) {
                    total += bank
                    offset = bank = 0
                    ranges++
                }
                next
            }
            { invalid = 1 }
            END {
                if (invalid || offset || !ranges || total % 1024) exit 1
                printf "%.0f\n", total / 1024
            }
        ') || return 1
        total_kib=$((total_kib + node_kib))
    done

    [ "$total_kib" -gt 0 ] || return 1
    printf '%s\n' "$total_kib"
}

read_memory() {
    mem_available=$(awk '$1 == "MemAvailable:" { print $2 }' /proc/meminfo)
    case "$mem_available" in
        ''|*[!0-9]*) die '无法读取可用内存 MemAvailable。' ;;
    esac
}

wait_for_memory() {
    local attempts=0
    while [ "$mem_available" -lt "$mem_required" ] && [ "$attempts" -lt 5 ]; do
        sleep 2
        read_memory
        attempts=$((attempts + 1))
    done
    [ "$mem_available" -ge "$mem_required" ]
}

prepare_network_service_stop() {
    [ -z "$flash_log" ] && [ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ] || return 0
    flash_log=$BACKUP_DIR/upgrade-proxy-flash.log
    : >> "$flash_log" || die "停止 $1 前无法打开日志 $flash_log。"
    log "停止 $1 可能断开 SSH，后续输出将写入 $flash_log。"
    # SSH 终端关闭后，继续执行当前任务。
    trap '' HUP PIPE
    exec </dev/null >> "$flash_log" 2>&1
}

service_is_running() {
    local path
    case "$1" in
        passwall|passwall2)
            # 通过代理进程的运行路径确认 PassWall 是否处于运行状态。
            path=/tmp/etc/$1/
            busybox pgrep -f "^${path}bin/|^([^[:space:]]*/)?(xray|sing-box)[[:space:]].*([[:space:]]|=)${path}" >/dev/null 2>&1
            ;;
        *) "/etc/init.d/$1" running >/dev/null 2>&1 ;;
    esac
}

free_memory() {
    local service init
    for service in dockerd docker containerd samba4 samba ksmbd wsdd2 passwall passwall2 xray tailscale tailscaled; do
        read_memory
        [ "$mem_available" -lt "$mem_required" ] || return 0
        init=/etc/init.d/$service
        [ -x "$init" ] && service_is_running "$service" || continue

        case "$service" in passwall|passwall2|xray|tailscale|tailscaled) prepare_network_service_stop "$service" ;; esac
        # 停止前先记录服务，便于在失败后恢复。
        stopped_services="$service $stopped_services"
        log "正在停止 $service 以释放内存。"
        "$init" stop || die "无法停止 $service。"
        read_memory
        if wait_for_memory; then
            log "停止 $service 后可用内存为 $mem_available KiB，足够复制固件。"
            return 0
        fi
        log "停止 $service 后可用内存为 $mem_available KiB，至少需要 $mem_required KiB。"
    done
}

usage() {
    printf '用法：sh %s [--check|--flash] [--direct|--proxy]\n默认只检查，--flash 才会刷写。无交互终端时默认直连。\n' "$0" >&2
}

mode=
connection=
for option do
    case "$option" in
        --check|--flash) [ -z "$mode" ] || { usage; exit 1; }; mode=${option#--} ;;
        --direct|--proxy) [ -z "$connection" ] || { usage; exit 1; }; connection=${option#--} ;;
        --help|-h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done
mode=${mode:-check}

for tool in curl ucode sha256sum sysupgrade; do
    command -v "$tool" >/dev/null 2>&1 || die "缺少必需命令 $tool。"
done

target=$(sed -n 's/^DISTRIB_TARGET=//p' /etc/openwrt_release | tr -d "'\"")
[ "$target" = 'qualcommax/ipq60xx' ] || die "不支持当前 OpenWrt 平台（${target:-未知}）。"
board=$(cat /tmp/sysinfo/board_name) || die '无法识别路由器机型。'
printf '%s\n' "$board" | grep -Eq '^[a-z0-9][a-z0-9_-]*[,.][a-z0-9][a-z0-9._-]*$' || die "无法匹配机型标识 $board。"
board_slug=$(printf '%s\n' "$board" | sed 's/[,.]/_/')
image_prefix=qualcommax-ipq60xx-$board_slug-squashfs-sysupgrade

flavor=LITE
if command -v hexdump >/dev/null 2>&1 && physical_kib=$(read_physical_memory 2>/dev/null); then
    if [ "$physical_kib" -ge "$STANDARD_PHYSICAL_KIB" ]; then
        flavor=standard
    fi
    memory_description="设备树报告内存 $((physical_kib / 1024)) MiB"
else
    mem_total=$(awk '$1 == "MemTotal:" { print $2 }' /proc/meminfo)
    case "$mem_total" in
        ''|0|*[!0-9]*) die '无法从设备树或 MemTotal 判定内存容量。' ;;
    esac
    if [ "$mem_total" -ge "$STANDARD_MEMTOTAL_KIB" ]; then
        flavor=standard
    fi
    memory_description="MemTotal 为 $mem_total KiB（用于估算内存档位）"
fi
if [ "$flavor" = LITE ]; then
    flavor_label='LITE 精简版'
else
    flavor_label='普通版'
fi
log "检测到机型 $board，$memory_description，已选择 $flavor_label。"

awk -v device="$BACKUP_DEVICE" -v mountpoint="$BACKUP_MOUNT" '
    $1 == device && $2 == mountpoint && $4 ~ /^rw(,|$)/ { found = 1 }
    END { exit !found }
' /proc/mounts || die "$BACKUP_DEVICE 未以读写方式挂载到 $BACKUP_MOUNT。"

select_connection

umask 077
mkdir -p "$BACKUP_DIR" || die "无法创建目录 $BACKUP_DIR。"

mkdir "$RAM_DIR" || die "无法取得升级锁 $RAM_DIR，请检查是否已有任务在运行。"
disk_work=
stopped_services=
flash_log=

discard_download() {
    [ -n "$disk_work" ] || return 0
    rm -f "$disk_work/image.part" "$disk_work/releases.json" \
        "$disk_work/releases.headers" "$disk_work/candidates" "$disk_work/curl.status" && rmdir "$disk_work" || return 1
    disk_work=
}

cleanup() {
    local service init
    discard_download || log "无法清理下载临时目录 $disk_work。"
    if [ -e "$RAM_DIR/image.bin" ]; then
        if rm -f "$RAM_DIR/image.bin"; then
            log "已删除临时固件 $RAM_DIR/image.bin。"
        else
            log "无法删除临时固件 $RAM_DIR/image.bin。"
        fi
    fi
    for service in $stopped_services; do
        init=/etc/init.d/$service
        service_is_running "$service" && continue
        log "正在恢复 $service。"
        "$init" start || log "无法恢复 $service。"
    done
    rmdir "$RAM_DIR"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

disk_work=$(mktemp -d "$BACKUP_DIR/.upgrade-proxy.XXXXXX") || die '无法在 eMMC 上创建临时工作目录。'
select_firmware
firmware=$BACKUP_DIR/$firmware_name
[ ! -d "$firmware" ] || die "固件保存路径 $firmware 已被同名目录占用。"
partial=$disk_work/image.part
log "正在从 GitHub 下载 $flavor_label 固件到 eMMC（$connection_label，$firmware_name）。"
download_firmware "$partial" "$download_url"
log '下载完成，正在核对发布记录中的 SHA-256。'
verify_image "$partial" || die '固件 SHA-256 校验失败。'
mv -f "$partial" "$firmware" || die '无法将已校验的固件保存到 eMMC。'
discard_download || die '无法清理下载临时目录。'
log "SHA-256 校验通过，固件已保存到 $firmware。"

image_bytes=$(wc -c < "$firmware") || die '无法读取固件大小。'
image_kib=$(((image_bytes + 1023) / 1024))
mem_required=$((image_kib + RAM_RESERVE_KIB))
tmp_available=$(df -Pk /tmp | awk 'NR == 2 { print $4 }')
read_memory
log "固件大小 $image_kib KiB，/tmp 剩余 ${tmp_available:-未知} KiB，可用内存 $mem_available KiB，至少需要 $mem_required KiB。"
[ -n "$tmp_available" ] && [ "$tmp_available" -ge "$image_kib" ] || die '/tmp 剩余空间不足。'
[ "$mode" != flash ] || free_memory
read_memory
[ "$mem_available" -ge "$mem_required" ] || die "可用内存不足，需要 $mem_required KiB，当前只有 $mem_available KiB。已校验的固件保存在 eMMC。"

ram_image=$RAM_DIR/image.bin
log '正在将固件复制到 /tmp。'
cp "$firmware" "$ram_image" || die '无法将固件复制到 /tmp。'
verify_image "$ram_image" || die '/tmp 中的固件未通过 SHA-256 校验。'
log '正在运行 sysupgrade -T 检查固件兼容性。'
sysupgrade -T "$ram_image" || die '固件兼容性检查失败。'

if [ "$mode" = check ]; then
    log '检查通过，已校验的固件保存在 eMMC。'
    exit 0
fi

read_memory
[ "$mem_available" -ge "$RAM_RESERVE_KIB" ] || die "复制后可用内存低于 $((RAM_RESERVE_KIB / 1024)) MiB 余量，已取消升级。"
# 刷写程序接管后可能结束当前进程，镜像要留给它读取。
trap - 0 INT TERM
trap '' HUP
log '正在将固件交给 sysupgrade，刷写期间 SSH 会断开。'
sysupgrade -v "$ram_image"
upgrade_status=$?
case "$upgrade_status" in
    # OpenWrt 接管刷写时，可能主动断开 ubus 连接。
    0|10) log '已交给 OpenWrt 刷写，临时文件将在重启后清空。' ;;
    *)
        # 超时或信号也可能发生在 OpenWrt 已接管刷写之后。
        if [ "$upgrade_status" -eq 7 ] || [ "$upgrade_status" -ge 128 ]; then
            log "sysupgrade 返回 $upgrade_status，暂时无法确认交接状态，已保留临时固件。"
            exit "$upgrade_status"
        fi
        trap cleanup 0
        die "sysupgrade 返回 $upgrade_status，正在恢复已停止的服务。"
        ;;
esac
