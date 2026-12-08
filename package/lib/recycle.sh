#!/usr/bin/env bash
# lxc-runner recycle: dọn hoặc rebuild runner container khi disk >= DISK_THRESHOLD,
# chỉ khi runner đang rảnh (không có job).
#
# Container cần xử lý = disk >= DISK_THRESHOLD, hoặc cần thay:
#   - lỗi thời khi FORCE_UPDATE=1 (/etc/lxc-runner-ct.env khác template / RUNNERS_PER_CT /
#     PCT_CORES / PCT_MEMORY hiện tại);
#   - thiếu runner: số runner online trên GitHub < số runner cấu hình trong container.
#     Lượt đầu chỉ start lại runner service; lượt sau vẫn thiếu thì thay (degraded.list);
#   - rebuild đêm (NIGHTLY_REBUILD=1): trong NIGHTLY_HOURS, disk > NIGHTLY_DISK_THRESHOLD
#     và clone đã >= NIGHTLY_MIN_AGE_HOURS giờ.
# Luồng cho mỗi container cần xử lý:
#   1. bận (GitHub API / Runner.Worker) → gỡ labels, giữ drain qua các lượt (draining.list,
#      tối đa MAX_DRAINING container) tới khi hết job
#   2. drain: gỡ custom labels trên GitHub, chờ, kiểm tra lại, stop runner service
#   3. số runner > MAX_RUNNERS → gỡ đăng ký + xóa container, không clone thêm
#   4. disk đầy, không cần thay: dọn (docker prune, _work, apt, journal) → disk < CLEAN_TARGET
#      thì trả runner về
#   5. còn lại → clone container mới từ template, gỡ đăng ký + xóa container cũ
#      (cần thay: tính chung giới hạn MAX_REBUILDS_PER_RUN, kể cả xóa ở bước 3)
#
# Container đang tắt (2 lượt liên tiếp, không bị lock, có runner trên GitHub):
#   gỡ đăng ký + xóa; tổng <= MAX_RUNNERS thì clone thay.
# Cuối lượt: FILL_TO_MAX=1 và tổng < MAX_RUNNERS → clone thêm (tối đa MAX_CLONES_PER_RUN).
#
# "Runner" trong MAX_RUNNERS / tổng = container LXC; mỗi container có RUNNERS_PER_CT runner GitHub.

set -uo pipefail

LXC_RUNNER_LIB="${LXC_RUNNER_LIB:-/usr/lib/lxc-runner}"
# shellcheck source=common.sh
source "$LXC_RUNNER_LIB/common.sh"
load_config
# Secrets stay shell-local so pct exec (which keeps the host env) never passes them into
# containers; clone_new hands the current token to clone.sh explicitly
export -n GITHUB_TOKEN SLACK_WEBHOOK_URL TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID

DRY_RUN="${DRY_RUN:-0}"
FORCE_UPDATE="${FORCE_UPDATE:-0}"           # 1 = rebuild container khác template/cấu hình hiện tại
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --force-update) FORCE_UPDATE=1 ;;
        *) err "Tham số không hợp lệ: $arg"; exit 2 ;;
    esac
done

DISK_THRESHOLD="${DISK_THRESHOLD:-90}"
CLEAN_TARGET="${CLEAN_TARGET:-80}"
CLEANUP="${CLEANUP:-1}"
MAX_REBUILDS_PER_RUN="${MAX_REBUILDS_PER_RUN:-1}"
MAX_RUNNERS="${MAX_RUNNERS:-}"              # rỗng = không giới hạn (luôn clone thay thế)
REBUILD_HOURS="${REBUILD_HOURS:-}"          # vd "1-6"; rỗng = bất kỳ lúc nào
LXC_IDS="${LXC_IDS:-}"                      # vd "101,102"; rỗng = tất cả runner
DRAIN_WAIT="${DRAIN_WAIT:-20}"              # giây chờ sau khi gỡ labels
ONLINE_WAIT="${ONLINE_WAIT:-180}"           # giây chờ runner mới online
STORAGE_MARGIN_GB="${STORAGE_MARGIN_GB:-10}"
PCT_STORAGE="${PCT_STORAGE:-local-lvm2}"
FILL_TO_MAX="${FILL_TO_MAX:-0}"             # 1 = clone thêm cho đủ MAX_RUNNERS
MAX_CLONES_PER_RUN="${MAX_CLONES_PER_RUN:-2}"
RUNNERS_PER_CT="${RUNNERS_PER_CT:-1}"
# Chỉ để kiểm tra cấu hình (cùng mặc định với clone.sh): VPN_RUNNER_LABEL không được nằm trong RUNNER_LABELS
RUNNER_LABELS="${RUNNER_LABELS:-vn-gaqc-docker}"
VPN_RUNNER_LABEL="${VPN_RUNNER_LABEL:-vn-vpnqc-docker}"
MAX_DRAINING="${MAX_DRAINING:-$MAX_REBUILDS_PER_RUN}"   # số container drain chờ job xong cùng lúc
NIGHTLY_REBUILD="${NIGHTLY_REBUILD:-0}"     # 1 = rebuild đêm container disk > NIGHTLY_DISK_THRESHOLD
NIGHTLY_HOURS="${NIGHTLY_HOURS:-21-6}"
NIGHTLY_DISK_THRESHOLD="${NIGHTLY_DISK_THRESHOLD:-50}"
NIGHTLY_MIN_AGE_HOURS="${NIGHTLY_MIN_AGE_HOURS:-12}"
RUN_TIME_BUDGET_MIN="${RUN_TIME_BUDGET_MIN:-40}"   # quá số phút này thì không bắt đầu clone mới
START_TS=$(date +%s)

REBUILT=0 REMOVED=0 CLEANED=0 ADDED=0 SKIPPED_BUSY=0 FAILED=0
BUDGET_USED=0    # rebuild + xóa do FORCE_UPDATE, giới hạn MAX_REBUILDS_PER_RUN
RUNNER_TOTAL=0   # số runner container hiện có (cập nhật khi xóa/clone trong lượt này)
RUNNERS='[]'
SAVED_LABELS='[]'   # [{id, labels}] — custom labels đã gỡ của các runner trong container
# Container đang drain chờ job xong: dòng "vmid<TAB>tên<TAB>SAVED_LABELS"
DRAIN_FILE="$LXC_RUNNER_STATE/draining.list"
DRAIN_PREV=$(cat "$DRAIN_FILE" 2>/dev/null || true)
DRAIN_NOW=""
DRAIN_PENDING=0  # container trong DRAIN_PREV chưa xét tới ở lượt này
DRAIN_NOW_N=0
WANT_TEMPLATE=""   # FORCE_UPDATE: "<SOURCE_CONTAINER_ID>:<hostname template>", đọc ở Main
# Container thấy đang tắt ở lượt trước / lượt này (chỉ xử lý khi tắt 2 lượt liên tiếp)
STOPPED_FILE="$LXC_RUNNER_STATE/stopped.list"
STOPPED_PREV=" $(cat "$STOPPED_FILE" 2>/dev/null | tr '\n' ' ') "
STOPPED_NOW=""
# Container thiếu runner online ở lượt trước / lượt này (lượt sau vẫn thiếu thì thay)
DEGRADED_FILE="$LXC_RUNNER_STATE/degraded.list"
DEGRADED_PREV=" $(cat "$DEGRADED_FILE" 2>/dev/null | tr '\n' ' ') "
DEGRADED_NOW=""

# ── Helpers ────────────────────────────────────────────────────────────────

# in_hours "S-E": giờ hiện tại trong [S, E), cho phép vắt qua nửa đêm (vd 21-6)
in_hours() {
    local start="${1%-*}" end="${1#*-}" h
    h=$((10#$(date +%H)))
    if [ "$start" -le "$end" ]; then
        [ "$h" -ge "$start" ] && [ "$h" -lt "$end" ]
    else
        [ "$h" -ge "$start" ] || [ "$h" -lt "$end" ]
    fi
}

in_rebuild_window() {
    [ -z "$REBUILD_HOURS" ] && return 0
    in_hours "$REBUILD_HOURS"
}

# Còn trong ngân sách thời gian của lượt: clone dưới tải nặng có thể mất ~1 giờ, lượt
# vượt TimeoutStartSec bị systemd giết giữa chừng và để lại container clone dở
time_left() {
    [ $(( $(date +%s) - START_TS )) -lt $((RUN_TIME_BUDGET_MIN * 60)) ]
}

# Được bắt đầu rebuild / clone thay thế ở lượt này?
can_rebuild() {
    [ "$BUDGET_USED" -lt "$MAX_REBUILDS_PER_RUN" ] && in_rebuild_window && time_left
}

# Trả về 0 = bận, 1 = rảnh, 2 = không xác định (coi như bận).
# Bận = bất kỳ runner nào của container bận trên GitHub, hoặc có Runner.Worker trong container.
runner_busy() {
    local vmid="$1" name="$2" all
    all=$(gh_list_runners) || return 2
    [ "$(ct_runners "$name" "$all" | jq 'any(.busy)')" = "true" ] && return 0
    ct_job_running "$vmid" && return 0
    return 1
}

# Gỡ custom labels của mọi runner trong container để GitHub không giao job mới; lưu vào SAVED_LABELS
remove_labels() {
    local runners="$1" id
    SAVED_LABELS=$(jq -c '[.[] | {id, labels: [.labels[] | select(.type == "custom") | .name]}
                           | select(.labels != [])]' <<< "$runners")
    [ "$SAVED_LABELS" = "[]" ] && return 0
    info "  Drain: gỡ labels $(jq -c 'map(.labels) | add | unique' <<< "$SAVED_LABELS") khỏi $(jq length <<< "$SAVED_LABELS") runner"
    for id in $(jq -r '.[].id' <<< "$SAVED_LABELS"); do
        gh_api DELETE "/orgs/${ORGNAME}/actions/runners/${id}/labels" > /dev/null ||
            warn "  Gỡ labels runner $id thất bại"
    done
}

restore_labels() {
    local id labels
    while IFS=$'\t' read -r id labels; do
        gh_api PUT "/orgs/${ORGNAME}/actions/runners/${id}/labels" \
            "$(jq -nc --argjson l "$labels" '{labels: $l}')" > /dev/null ||
            warn "  Trả lại labels thất bại — kiểm tra runner $id trên GitHub"
    done < <(jq -r '.[] | select(.labels != []) | [.id, (.labels | tojson)] | @tsv' <<< "$SAVED_LABELS")
}

# Giữ container ở trạng thái drain sang lượt sau (labels đã gỡ, chờ job xong)
keep_draining() {
    DRAIN_NOW+="$1"$'\t'"$2"$'\t'"${SAVED_LABELS}"$'\n'
    DRAIN_NOW_N=$((DRAIN_NOW_N + 1))
}

drain_slot_free() {
    [ $((DRAIN_PENDING + DRAIN_NOW_N)) -lt "$MAX_DRAINING" ]
}

# Gỡ labels, chờ, kiểm tra lại, stop runner service. Bỏ qua gỡ labels khi đã drain từ lượt trước.
# Trả về 0 nếu drain xong; 1 nếu runner nhận job trong lúc drain (giữ drain nếu còn chỗ,
# ngược lại trả labels).
drain() {
    local vmid="$1" name="$2" runners="$3" was_draining="$4" rc
    if [ "$was_draining" = "0" ]; then
        remove_labels "$runners"
        sleep "$DRAIN_WAIT"
        runner_busy "$vmid" "$name"; rc=$?
        if [ "$rc" -ne 1 ]; then
            if [ "$rc" -eq 0 ] && [ "$SAVED_LABELS" != "[]" ] && drain_slot_free; then
                info "  Runner nhận job trong lúc drain — giữ drain, chờ job xong"
                keep_draining "$vmid" "$name"
            else
                warn "  Runner nhận job trong lúc drain — trả lại labels, bỏ qua"
                restore_labels
            fi
            return 1
        fi
    fi

    ct_runner_service stop "$vmid" || warn "  Stop runner service thất bại"
    return 0
}

# Khởi động lại runner service và trả lại labels đã gỡ
undrain() {
    local vmid="$1"
    ct_runner_service start "$vmid" || warn "  Start runner service thất bại"
    restore_labels
}

# FORCE_UPDATE: so /etc/lxc-runner-ct.env (clone.sh ghi khi tạo) với cấu hình hiện tại.
# 0 = lỗi thời (in lý do), 1 = khớp, 2 = không đọc được (container đang khởi động…) → không kết luận.
# Container tạo trước 0.0.6.1x5 không có file → lỗi thời.
ct_outdated() {
    local marker key got want
    marker=$(pct exec "$1" -- sh -c 'cat /etc/lxc-runner-ct.env 2>/dev/null; true') || return 2
    for key in TEMPLATE RUNNERS CORES MEMORY; do
        case "$key" in
            TEMPLATE) want="$WANT_TEMPLATE" ;;
            RUNNERS)  want="$RUNNERS_PER_CT" ;;
            CORES)    want="${PCT_CORES:-}" ;;
            MEMORY)   want="${PCT_MEMORY:-}" ;;
        esac
        got=$(sed -n "s/^${key}=//p" <<< "$marker")
        if [ "$got" != "$want" ]; then
            echo "lỗi thời: ${key} ${got:-?} ≠ ${want:-?}"
            return 0
        fi
    done
    return 1
}

# Rebuild đêm: 0 = đến hạn (in lý do), 1 = không. Chỉ exec vào container khi disk vượt ngưỡng.
# Container không có CLONED_AT (clone trước 0.0.6.1x5.3) coi như đủ tuổi.
nightly_due() {
    local vmid="$1" used="$2" marker cloned age
    [ "$NIGHTLY_REBUILD" = "1" ] && [ -n "$used" ] && in_hours "$NIGHTLY_HOURS" || return 1
    [ "$used" -gt "$NIGHTLY_DISK_THRESHOLD" ] || return 1
    marker=$(pct exec "$vmid" -- sh -c 'cat /etc/lxc-runner-ct.env 2>/dev/null; true') || return 1
    cloned=$(sed -n 's/^CLONED_AT=//p' <<< "$marker")
    if [[ "$cloned" =~ ^[0-9]+$ ]]; then
        age=$(( ($(date +%s) - cloned) / 3600 ))
        [ "$age" -ge "$NIGHTLY_MIN_AGE_HOURS" ] || return 1
    fi
    echo "rebuild đêm: disk ${used}% > ${NIGHTLY_DISK_THRESHOLD}%${age:+, clone ${age} giờ trước}"
}

# In "<online>/<cấu hình>": runner online trên GitHub / số thư mục runner đã đăng ký trong container.
# Đủ RUNNERS_PER_CT runner online thì không cần exec vào container.
ct_runner_health() {
    local vmid="$1" name="$2" online expected
    online=$(ct_runners "$name" "$RUNNERS" | jq 'map(select(.status == "online")) | length')
    if [ "$online" -ge "$RUNNERS_PER_CT" ]; then
        echo "$online/$online"
        return 0
    fi
    expected=$(pct exec "$vmid" -- sh -c 'ls -d /root/actions-runner*/.runner 2>/dev/null | wc -l') || return 1
    echo "$online/$((expected))"
}

cleanup_ct() {
    pct exec "$1" -- bash -c '
        docker system prune -af > /dev/null 2>&1 || true
        docker volume prune -f > /dev/null 2>&1 || true
        for w in /root/actions-runner*/_work; do
            [ -d "$w" ] || continue
            find "$w" -mindepth 1 -maxdepth 1 ! -name _tool ! -name _actions -exec rm -rf {} +
        done
        apt-get clean
        journalctl --vacuum-size=100M > /dev/null 2>&1 || true
        rm -rf /root/.npm/_cacache
        find /tmp -mindepth 1 -mtime +1 -delete 2>/dev/null || true
    '
}

# Clone runner mới qua clone.sh, đặt NEW_ID. Log của clone.sh đi ra stderr (journal).
clone_new() {
    local logf rc
    NEW_ID=""
    gh_auth_refresh || return 1
    logf=$(mktemp)
    GITHUB_TOKEN="$GH_AUTH_TOKEN" "$LXC_RUNNER_LIB/clone.sh" < /dev/null 9>&- 2>&1 | tee "$logf" >&2
    rc=${PIPESTATUS[0]}
    NEW_ID=$(sed -n 's/^NEW_PCTID=\([0-9]*\)$/\1/p' "$logf" | tail -n1)
    rm -f "$logf"
    [ "$rc" -eq 0 ] && [ -n "$NEW_ID" ]
}

# Chờ đủ RUNNERS_PER_CT runner của container mới online
wait_online() {
    local name="$1" waited=0 all online
    while [ "$waited" -lt "$ONLINE_WAIT" ]; do
        all=$(gh_list_runners) || all='[]'
        online=$(ct_runners "$name" "$all" | jq 'map(select(.status == "online")) | length')
        if [ "${online:-0}" -ge "$RUNNERS_PER_CT" ]; then
            return 0
        fi
        sleep 10
        waited=$((waited + 10))
    done
    return 1
}

destroy_ct() {
    local vmid="$1" runners="$2" id
    for id in $(jq -r '.[].id' <<< "$runners"); do
        gh_api DELETE "/orgs/${ORGNAME}/actions/runners/${id}" > /dev/null ||
            warn "  Gỡ đăng ký runner $id thất bại — runner sẽ offline, xóa tay trên GitHub"
    done
    pct stop "$vmid" > /dev/null 2>&1 || true
    # VMID có thể được dùng lại ngay (cùng tên trong ngày): không để container mới thừa hưởng
    DEGRADED_NOW=$(tr ' ' '\n' <<< "$DEGRADED_NOW" | grep -v "^${vmid}:" | tr '\n' ' ')
    pct destroy "$vmid" --purge
}

# Đủ chỗ trên storage để clone trước khi xóa container cũ?
# Không đọc được số liệu → coi như đủ (clone trước là hướng an toàn: lỗi thì giữ container cũ)
storage_allows_clone_first() {
    local node avail need
    node=$(pve_node)
    avail=$(pvesh get "/nodes/${node}/storage/${PCT_STORAGE}/status" --output-format json 2>/dev/null | jq '.avail // empty | floor')
    need=$(pvesh get "/nodes/${node}/lxc/${SOURCE_CONTAINER_ID}/status/current" --output-format json 2>/dev/null | jq '.maxdisk // empty | floor')
    if [ -z "$avail" ] || [ -z "$need" ]; then
        warn "  Không đọc được dung lượng storage ${PCT_STORAGE} — clone trước"
        return 0
    fi
    need=$((need + STORAGE_MARGIN_GB * 1024 * 1024 * 1024))
    [ "$avail" -ge "$need" ]
}

rebuild() {
    local vmid="$1" name="$2" runners="$3" new_name

    if storage_allows_clone_first; then
        info "  Rebuild (clone trước, xóa sau)"
        if ! clone_new; then
            notify "❌ LXC rebuild FAILED | ${vmid} (${name}) | clone lỗi — giữ container cũ"
            undrain "$vmid"
            return 1
        fi
        new_name=$(pct config "$NEW_ID" | awk '/^hostname:/ {print $2}')
        if ! wait_online "$new_name"; then
            notify "❌ LXC rebuild FAILED | runner mới ${NEW_ID} (${new_name}) không online sau ${ONLINE_WAIT}s — giữ container cũ ${vmid}, kiểm tra ${NEW_ID}"
            undrain "$vmid"
            return 1
        fi
        destroy_ct "$vmid" "$runners"
    else
        info "  Rebuild (storage ${PCT_STORAGE} không đủ chỗ — xóa trước, clone sau)"
        destroy_ct "$vmid" "$runners"
        if ! clone_new; then
            notify "❌ LXC rebuild FAILED | đã xóa ${vmid} (${name}) nhưng clone lỗi — thiếu 1 runner"
            return 1
        fi
        new_name=$(pct config "$NEW_ID" | awk '/^hostname:/ {print $2}')
        wait_online "$new_name" ||
            notify "⚠️ LXC rebuild | runner mới ${NEW_ID} (${new_name}) chưa online sau ${ONLINE_WAIT}s"
    fi

    notify "✅ LXC rebuilt | ${vmid} (${name}) → ${NEW_ID} (${new_name})"
    return 0
}

# ── Per-container ──────────────────────────────────────────────────────────

# Container đang tắt: gỡ đăng ký + xóa; tổng <= MAX_RUNNERS thì clone thay.
# Chỉ xử lý khi đã tắt từ lượt trước, không bị lock, và có runner cùng tên trên GitHub
# (không exec vào container tắt được để kiểm tra .runner — tránh xóa nhầm template cũ).
process_stopped() {
    local vmid="$1" name="$2" lock="$3" runners new_name

    if [ "$lock" != "-" ]; then
        info "[$vmid] $name: stopped, đang bị lock '$lock' — bỏ qua"
        return 0
    fi
    if [[ "$STOPPED_PREV" != *" $vmid:$name "* ]]; then
        STOPPED_NOW+="$vmid:$name "
        warn "[$vmid] $name: stopped — xử lý nếu lượt sau vẫn tắt"
        return 0
    fi

    runners=$(ct_runners "$name" "$RUNNERS")
    if [ "$runners" = "[]" ]; then
        STOPPED_NOW+="$vmid:$name "
        warn "[$vmid] $name: stopped nhưng không có runner cùng tên trên GitHub — không xóa (kiểm tra tay)"
        return 0
    fi
    if [ "$(jq 'any(.busy)' <<< "$runners")" = "true" ]; then
        STOPPED_NOW+="$vmid:$name "
        warn "[$vmid] $name: stopped nhưng GitHub báo busy — bỏ qua"
        return 0
    fi

    local over_max=0
    if [ -n "$MAX_RUNNERS" ] && [ "$RUNNER_TOTAL" -gt "$MAX_RUNNERS" ]; then
        over_max=1
    fi
    if [ "$over_max" = "0" ] && { [ "$BUDGET_USED" -ge "$MAX_REBUILDS_PER_RUN" ] || ! time_left; }; then
        STOPPED_NOW+="$vmid:$name "
        warn "[$vmid] $name: stopped — chờ lượt rebuild sau (giới hạn mỗi lượt / hết thời gian lượt)"
        return 0
    fi

    if [ "$DRY_RUN" = "1" ] || ! in_rebuild_window; then
        local why="[DRY-RUN]"
        [ "$DRY_RUN" = "1" ] || why="ngoài khung giờ ${REBUILD_HOURS}, lượt sau"
        STOPPED_NOW+="$vmid:$name "
        if [ "$over_max" = "1" ]; then
            info "[$vmid] $name: stopped — ${why} sẽ xóa, không clone (${RUNNER_TOTAL} > max ${MAX_RUNNERS})"
        else
            info "[$vmid] $name: stopped — ${why} sẽ xóa + clone thay"
        fi
        return 0
    fi

    warn "[$vmid] $name: stopped 2 lượt liên tiếp — xóa"
    if ! destroy_ct "$vmid" "$runners"; then
        notify "❌ LXC remove FAILED | ${vmid} (${name}) đang tắt"
        FAILED=$((FAILED + 1))
        return 0
    fi
    RUNNER_TOTAL=$((RUNNER_TOTAL - 1))

    if [ "$over_max" = "1" ]; then
        REMOVED=$((REMOVED + 1))
        notify "🗑️ LXC removed | ${vmid} (${name}) đang tắt | còn ${RUNNER_TOTAL}/${MAX_RUNNERS} runner"
        return 0
    fi

    if ! clone_new; then
        notify "❌ LXC replace FAILED | đã xóa ${vmid} (${name}) đang tắt nhưng clone lỗi — thiếu 1 runner"
        FAILED=$((FAILED + 1))
        return 0
    fi
    RUNNER_TOTAL=$((RUNNER_TOTAL + 1))
    REBUILT=$((REBUILT + 1))
    BUDGET_USED=$((BUDGET_USED + 1))
    new_name=$(pct config "$NEW_ID" | awk '/^hostname:/ {print $2}')
    wait_online "$new_name" ||
        notify "⚠️ LXC replace | runner mới ${NEW_ID} (${new_name}) chưa online sau ${ONLINE_WAIT}s"
    notify "♻️ LXC replaced | ${vmid} (${name}) đang tắt → ${NEW_ID} (${new_name})"
}

# FILL_TO_MAX: clone thêm cho đủ MAX_RUNNERS (tối đa MAX_CLONES_PER_RUN mỗi lượt)
fill_to_max() {
    local missing n i new_name
    [ "$FILL_TO_MAX" = "1" ] && [ -n "$MAX_RUNNERS" ] || return 0
    if [ -n "$LXC_IDS" ]; then
        info "Fill: bỏ qua vì đang giới hạn LXC_IDS"
        return 0
    fi

    missing=$((MAX_RUNNERS - RUNNER_TOTAL))
    [ "$missing" -gt 0 ] || return 0
    n=$(( missing < MAX_CLONES_PER_RUN ? missing : MAX_CLONES_PER_RUN ))

    if [ "$DRY_RUN" = "1" ]; then
        info "Fill: [DRY-RUN] thiếu ${missing} runner (${RUNNER_TOTAL}/${MAX_RUNNERS}) — sẽ clone thêm ${n}"
        return 0
    fi
    if ! in_rebuild_window; then
        info "Fill: thiếu ${missing} runner — ngoài khung giờ ${REBUILD_HOURS}, chờ lượt sau"
        return 0
    fi

    info "Fill: thiếu ${missing} runner (${RUNNER_TOTAL}/${MAX_RUNNERS}) — clone thêm ${n}"
    for ((i = 1; i <= n; i++)); do
        if ! time_left; then
            info "Fill: hết ${RUN_TIME_BUDGET_MIN} phút của lượt — clone tiếp ở lượt sau"
            break
        fi
        if ! storage_allows_clone_first; then
            warn "Fill: storage ${PCT_STORAGE} không đủ chỗ — dừng"
            break
        fi
        if ! clone_new; then
            notify "❌ LXC fill FAILED | clone lỗi (${RUNNER_TOTAL}/${MAX_RUNNERS})"
            FAILED=$((FAILED + 1))
            break
        fi
        RUNNER_TOTAL=$((RUNNER_TOTAL + 1))
        ADDED=$((ADDED + 1))
        new_name=$(pct config "$NEW_ID" | awk '/^hostname:/ {print $2}')
        wait_online "$new_name" ||
            warn "Fill: runner mới ${NEW_ID} (${new_name}) chưa online sau ${ONLINE_WAIT}s"
    done
    [ "$ADDED" -gt 0 ] && notify "➕ LXC fill | clone thêm ${ADDED} → ${RUNNER_TOTAL}/${MAX_RUNNERS} runner"
    return 0
}

process_ct() {
    local vmid="$1" name="$2" status="$3" lock="$4" disk="$5" maxdisk="$6"
    local pct_used runners after rc full=0 replace=0 why="" was_draining=0 prev health

    prev=$(awk -F'\t' -v v="$vmid" -v n="$name" '$1 == v && $2 == n {print $3; exit}' <<< "$DRAIN_PREV")
    if [ -n "$prev" ]; then
        was_draining=1
        SAVED_LABELS="$prev"
        DRAIN_PENDING=$((DRAIN_PENDING - 1))
    else
        SAVED_LABELS='[]'
    fi

    if [ "$status" != "running" ]; then
        # Giữ trạng thái drain (nếu có) — container bị xóa thì lượt sau tự rơi khỏi danh sách
        [ "$was_draining" = "1" ] && keep_draining "$vmid" "$name"
        if [ "$status" = "stopped" ]; then
            process_stopped "$vmid" "$name" "$lock"
        else
            info "[$vmid] $name: $status — bỏ qua"
        fi
        return 0
    fi

    if [ "$maxdisk" -gt 0 ]; then
        pct_used=$((disk * 100 / maxdisk))
    else
        pct_used=$(ct_disk_pct "$vmid")
    fi
    [ -n "$pct_used" ] && [ "$pct_used" -ge "$DISK_THRESHOLD" ] && full=1
    if [ "$FORCE_UPDATE" = "1" ]; then
        why=$(ct_outdated "$vmid"); rc=$?
        if [ "$rc" -eq 0 ]; then
            replace=1
        elif [ "$rc" -eq 2 ]; then
            warn "[$vmid] $name: không đọc được /etc/lxc-runner-ct.env — bỏ qua force update lượt này"
        fi
    fi
    # Runner chết / mất đăng ký: Restart=always (clone ≥ 0.0.6.1x5) thường tự cứu; còn thiếu thì
    # lượt này start lại service, lượt sau vẫn thiếu thì thay container
    if [ "$replace" = "0" ] && health=$(ct_runner_health "$vmid" "$name") &&
        [ "${health%/*}" -lt "${health#*/}" ]; then
        DEGRADED_NOW+="$vmid:$name "
        if [[ "$DEGRADED_PREV" == *" $vmid:$name "* ]]; then
            replace=1
            why="thiếu runner: ${health} online sau khi start lại"
        else
            warn "[$vmid] $name: chỉ ${health} runner online — start lại runner service, lượt sau vẫn thiếu thì thay"
            [ "$DRY_RUN" = "1" ] || ct_runner_service start "$vmid" || warn "  Start runner service thất bại"
        fi
    fi
    # Rebuild đêm: đi luồng "cần thay" (bận thì gỡ labels chờ job xong, rảnh thì rebuild, không dọn).
    # Hết khung giờ khi đang drain → lượt sau không còn cần thay → trả labels.
    if [ "$full" = "0" ] && [ "$replace" = "0" ] && why=$(nightly_due "$vmid" "$pct_used"); then
        replace=1
    fi

    if [ "$full" = "0" ] && [ "$replace" = "0" ]; then
        if [ "$was_draining" = "1" ]; then
            info "[$vmid] $name: disk ${pct_used:-?}% — không còn cần xử lý, trả lại labels"
            [ "$DRY_RUN" = "1" ] || undrain "$vmid"
        else
            info "[$vmid] $name: disk ${pct_used:-?}% — OK"
        fi
        return 0
    fi

    if [ "$full" = "1" ]; then
        warn "[$vmid] $name: disk ${pct_used}% >= ${DISK_THRESHOLD}%${why:+ · $why}"
    else
        warn "[$vmid] $name: cần thay — $why"
    fi

    if ! ct_has_runner "$vmid"; then
        warn "  Không có /root/actions-runner*/.runner — không phải runner đã đăng ký, bỏ qua"
        return 0
    fi

    runners=$(ct_runners "$name" "$RUNNERS")
    [ "$runners" = "[]" ] && warn "  Runner '$name' không có trên GitHub"

    local over_max=0
    if [ -n "$MAX_RUNNERS" ] && [ "$RUNNER_TOTAL" -gt "$MAX_RUNNERS" ]; then
        over_max=1
    fi
    # Chỉ cần thay (disk chưa đầy): cần còn lượt rebuild và trong khung giờ, kể cả để bắt đầu drain
    local can_update=1
    if [ "$full" = "0" ] && ! can_rebuild; then
        can_update=0
    fi

    runner_busy "$vmid" "$name"; rc=$?
    if [ "$rc" -ne 1 ]; then
        SKIPPED_BUSY=$((SKIPPED_BUSY + 1))
        if [ "$was_draining" = "1" ]; then
            info "  Đang drain — chờ job xong"
            keep_draining "$vmid" "$name"
        elif [ "$DRY_RUN" = "1" ]; then
            info "  [DRY-RUN] Runner đang bận — sẽ gỡ labels, chờ job xong"
        elif [ "$rc" -eq 0 ] && [ "$runners" != "[]" ] && [ "$can_update" = "1" ] && drain_slot_free; then
            remove_labels "$runners"
            info "  Runner đang bận — đã gỡ labels, chờ job xong (lượt sau)"
            keep_draining "$vmid" "$name"
        else
            info "  Runner đang bận — thử lại lần sau"
        fi
        return 0
    fi

    if [ "$DRY_RUN" = "1" ]; then
        if [ "$full" = "0" ] && [ "$can_update" = "0" ]; then
            info "  [DRY-RUN] Sẽ rebuild ở lượt sau (giới hạn mỗi lượt / khung giờ)"
        elif [ "$over_max" = "1" ]; then
            info "  [DRY-RUN] ${RUNNER_TOTAL} runner > max ${MAX_RUNNERS} — sẽ drain → xóa, không clone thêm"
            [ "$full" = "0" ] && BUDGET_USED=$((BUDGET_USED + 1))
        elif [ "$replace" = "1" ]; then
            info "  [DRY-RUN] Sẽ drain → rebuild"
            BUDGET_USED=$((BUDGET_USED + 1))
        else
            info "  [DRY-RUN] Sẽ drain → dọn → rebuild nếu vẫn >= ${CLEAN_TARGET}%"
        fi
        return 0
    fi

    if [ "$can_update" = "0" ]; then
        # Đã drain từ trước: giữ nguyên, không để job mới vào trong lúc chờ lượt rebuild
        [ "$was_draining" = "1" ] && keep_draining "$vmid" "$name"
        info "  Cần thay — chờ lượt rebuild sau (giới hạn mỗi lượt / khung giờ / thời gian lượt)"
        return 0
    fi

    if ! drain "$vmid" "$name" "$runners" "$was_draining"; then
        SKIPPED_BUSY=$((SKIPPED_BUSY + 1))
        return 0
    fi

    # Vượt số lượng tối đa: xóa luôn, không dọn, không clone thay thế
    if [ "$over_max" = "1" ]; then
        if ! in_rebuild_window; then
            undrain "$vmid"
            warn "  Ngoài khung giờ ${REBUILD_HOURS} — chờ lượt sau để xóa"
            return 0
        fi
        if destroy_ct "$vmid" "$runners"; then
            RUNNER_TOTAL=$((RUNNER_TOTAL - 1))
            REMOVED=$((REMOVED + 1))
            [ "$full" = "0" ] && BUDGET_USED=$((BUDGET_USED + 1))
            notify "🗑️ LXC removed | ${vmid} (${name}) | disk ${pct_used}%${why:+ | $why} | còn ${RUNNER_TOTAL}/${MAX_RUNNERS} runner"
        else
            notify "❌ LXC remove FAILED | ${vmid} (${name})"
            FAILED=$((FAILED + 1))
        fi
        return 0
    fi

    # Cần thay thì rebuild luôn, dọn cũng vô ích
    if [ "$CLEANUP" = "1" ] && [ "$replace" = "0" ]; then
        info "  Dọn container..."
        cleanup_ct "$vmid" || warn "  Dọn có lỗi"
        after=$(ct_disk_pct "$vmid")
        info "  Sau khi dọn: ${after:-?}%"
        if [ -n "$after" ] && [ "$after" -lt "$CLEAN_TARGET" ]; then
            undrain "$vmid"
            notify "🧹 LXC cleaned | ${vmid} (${name}) | ${pct_used}% → ${after}%"
            CLEANED=$((CLEANED + 1))
            return 0
        fi
    fi

    if ! can_rebuild; then
        undrain "$vmid"
        # Log only: notifying here would repeat every timer tick until the rebuild happens
        warn "  Disk vẫn ${after:-$pct_used}% — chờ lượt rebuild sau (giới hạn mỗi lượt / khung giờ / thời gian lượt)"
        return 0
    fi

    if rebuild "$vmid" "$name" "$runners"; then
        REBUILT=$((REBUILT + 1))
        BUDGET_USED=$((BUDGET_USED + 1))
    else
        FAILED=$((FAILED + 1))
    fi
}

# ── Main ───────────────────────────────────────────────────────────────────

require_root
require_token

# Shared with `lxc-runner clone/template`: never act while a clone is half-done
if ! lock_or_skip; then
    info "Đang có recycle/clone/template khác chạy — bỏ qua lượt này"
    exit 0
fi

info "Recycle: threshold ${DISK_THRESHOLD}%, clean target ${CLEAN_TARGET}%, dry-run ${DRY_RUN}, force-update ${FORCE_UPDATE}, nightly ${NIGHTLY_REBUILD}"

if ! [[ "$RUNNERS_PER_CT" =~ ^[1-9][0-9]*$ ]]; then
    err "RUNNERS_PER_CT phải là số nguyên dương: '$RUNNERS_PER_CT'"
    exit 2
fi
# clone.sh từ chối cấu hình này; kiểm tra sớm để không xóa LXC cũ rồi mới thấy clone lỗi
if [[ ",${RUNNER_LABELS}," == *",${VPN_RUNNER_LABEL},"* ]]; then
    err "VPN_RUNNER_LABEL '${VPN_RUNNER_LABEL}' không được nằm trong RUNNER_LABELS '${RUNNER_LABELS}'"
    exit 2
fi
if ! [[ "$RUN_TIME_BUDGET_MIN" =~ ^[1-9][0-9]*$ ]]; then
    err "RUN_TIME_BUDGET_MIN phải là số nguyên dương: '$RUN_TIME_BUDGET_MIN'"
    exit 2
fi
if [ "$NIGHTLY_REBUILD" = "1" ]; then
    if ! [[ "$NIGHTLY_HOURS" =~ ^([0-9]|1[0-9]|2[0-3])-([0-9]|1[0-9]|2[0-4])$ ]] ||
        ! [[ "$NIGHTLY_DISK_THRESHOLD" =~ ^[0-9]+$ ]] || ! [[ "$NIGHTLY_MIN_AGE_HOURS" =~ ^[0-9]+$ ]]; then
        err "NIGHTLY_HOURS (vd 21-6), NIGHTLY_DISK_THRESHOLD, NIGHTLY_MIN_AGE_HOURS không hợp lệ"
        exit 2
    fi
    in_hours "$NIGHTLY_HOURS" &&
        info "Rebuild đêm: trong khung ${NIGHTLY_HOURS} — LXC disk > ${NIGHTLY_DISK_THRESHOLD}%, clone >= ${NIGHTLY_MIN_AGE_HOURS} giờ"
fi

if [ "$FORCE_UPDATE" = "1" ]; then
    # Cùng cách clone.sh ghi TEMPLATE vào container
    tpl_name=$(pct config "$SOURCE_CONTAINER_ID" 2>/dev/null | awk '/^hostname:/ {print $2}')
    if [ -z "$tpl_name" ]; then
        err "Không đọc được template ${SOURCE_CONTAINER_ID} — dừng (FORCE_UPDATE cần template để so sánh)"
        exit 1
    fi
    WANT_TEMPLATE="${SOURCE_CONTAINER_ID}:${tpl_name}"
    info "Force update → template ${WANT_TEMPLATE}, ${RUNNERS_PER_CT} runner, ${PCT_CORES:-?} core, ${PCT_MEMORY:-?} MiB"
fi

if ! RUNNERS=$(gh_list_runners); then
    err "Không đọc được danh sách runner từ GitHub — dừng để tránh xóa nhầm runner đang chạy job"
    exit 1
fi

CTS=$(pve_list_runner_cts) || { err "Không đọc được danh sách container"; exit 1; }
# Đếm trên toàn bộ runner (kể cả container đang tắt), trước khi lọc LXC_IDS
RUNNER_TOTAL=$(jq 'length' <<< "$CTS")
if [ -n "$MAX_RUNNERS" ] && ! [[ "$MAX_RUNNERS" =~ ^[0-9]+$ ]]; then
    err "MAX_RUNNERS phải là số nguyên: '$MAX_RUNNERS'"
    exit 2
fi
info "Runners: ${RUNNER_TOTAL}${MAX_RUNNERS:+ (max ${MAX_RUNNERS})} LXC × ${RUNNERS_PER_CT} runner"
ALL_CTS="$CTS"
if [ -n "$LXC_IDS" ]; then
    CTS=$(jq -c --arg ids "$LXC_IDS" '($ids | split(",") | map(tonumber)) as $f | map(select(.vmid as $v | $f | index($v)))' <<< "$CTS")
fi
# Bỏ dòng drain của container không còn tồn tại (đã xóa / VMID dùng lại)
DRAIN_PREV=$(jq -r '.[] | "\(.vmid)\t\(.name)"' <<< "$ALL_CTS" |
    awk -F'\t' 'NR == FNR {ok[$1 FS $2] = 1; next} ($1 FS $2) in ok' - <(printf '%s\n' "$DRAIN_PREV"))
DRAIN_PENDING=$(grep -c . <<< "$DRAIN_PREV")

# Read the list on fd 3: pct exec inside the loop would otherwise consume stdin
# Empty lock → "-": consecutive tabs would collapse into one field in `read`
while IFS=$'\t' read -r vmid name status lock disk maxdisk <&3; do
    # Keep the cached token fresh in this shell; $(...) subshells inherit it
    gh_auth_refresh || warn "Làm mới token GitHub thất bại"
    process_ct "$vmid" "$name" "$status" "$lock" "$disk" "$maxdisk"
# Disk cao trước: giới hạn rebuild / drain mỗi lượt dành cho container đầy nhất
done 3< <(jq -r 'sort_by(if .maxdisk > 0 then -(.disk / .maxdisk) else 0 end) | .[]
                 | [.vmid, .name, .status, (if .lock == "" then "-" else .lock end),
                    (.disk | floor), (.maxdisk | floor)] | @tsv' <<< "$CTS")

fill_to_max

# Remember containers still stopped for the next run (only when scanning all)
[ -z "$LXC_IDS" ] && echo "$STOPPED_NOW" | tr ' ' '\n' | sed '/^$/d' > "$STOPPED_FILE"
# Dry-run không start lại service → không ghi, để lượt chạy thật vẫn thử start trước
[ -z "$LXC_IDS" ] && [ "$DRY_RUN" != "1" ] &&
    echo "$DEGRADED_NOW" | tr ' ' '\n' | sed '/^$/d' > "$DEGRADED_FILE"
# Container đang drain; chạy với LXC_IDS thì giữ dòng của container không được xét
if [ "$DRY_RUN" != "1" ]; then
    {
        printf '%s' "$DRAIN_NOW"
        [ -n "$LXC_IDS" ] && awk -F'\t' -v ids=",$LXC_IDS," 'index(ids, "," $1 ",") == 0' <<< "$DRAIN_PREV"
    } | sed '/^$/d' > "$DRAIN_FILE"
fi

info "Xong: rebuilt ${REBUILT}, removed ${REMOVED}, added ${ADDED}, cleaned ${CLEANED}, bận ${SKIPPED_BUSY}, đang drain ${DRAIN_NOW_N}, lỗi ${FAILED} — còn ${RUNNER_TOTAL} runner"
[ "$FAILED" -eq 0 ]
