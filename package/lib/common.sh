#!/usr/bin/env bash
# Shared helpers for lxc-runner (sourced, not executed)

LXC_RUNNER_LIB="${LXC_RUNNER_LIB:-/usr/lib/lxc-runner}"
LXC_RUNNER_STATE="${LXC_RUNNER_STATE:-/var/lib/lxc-runner}"
LXC_RUNNER_CONFIG="${LXC_RUNNER_CONFIG:-/etc/lxc-runner/lxc-runner.env}"

log()  { echo -e "\033[33m$*\033[0m"; }
info() { echo "[$(date '+%F %T')] $*"; }
warn() { echo "[$(date '+%F %T')] WARN: $*" >&2; }
err()  { echo "[$(date '+%F %T')] ERROR: $*" >&2; }

# Load KEY=VALUE config. Variables already set in the environment win,
# so `PCT_CORES=6 lxc-runner clone` overrides the file.
load_config() {
    local line key value
    [ -r "$LXC_RUNNER_CONFIG" ] && while IFS= read -r line || [ -n "$line" ]; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in ''|'#'*) continue ;; esac
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        value="${line#*=}"
        [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        # Strip one pair of surrounding quotes; value is taken literally (no eval)
        if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then
            value="${BASH_REMATCH[1]}"
        fi
        if [ -z "${!key+x}" ]; then
            export "$key=$value"
        fi
    done < "$LXC_RUNNER_CONFIG"

    : "${ORGNAME:=Gravity-Global}"
    : "${SOURCE_CONTAINER_ID:=100}"
    : "${LXC_NAME_PATTERN:=^github-runner-}"
    export ORGNAME SOURCE_CONTAINER_ID LXC_NAME_PATTERN
}

require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        err "Cần chạy bằng root"
        exit 1
    fi
}

# Auth: GitHub App khi GITHUB_APP_ID được đặt, ngược lại PAT (GITHUB_TOKEN).
# Kiểm tra cấu hình và lấy token ngay để lỗi hiện sớm.
require_token() {
    if [ -n "${GITHUB_APP_ID:-}" ]; then
        if [ -z "${GITHUB_APP_INSTALLATION_ID:-}" ]; then
            err "GITHUB_APP_INSTALLATION_ID chưa được đặt trong $LXC_RUNNER_CONFIG"
            exit 1
        fi
        if [ ! -r "${GITHUB_APP_PRIVATE_KEY_FILE:-}" ]; then
            err "Không đọc được private key GITHUB_APP_PRIVATE_KEY_FILE='${GITHUB_APP_PRIVATE_KEY_FILE:-}'"
            exit 1
        fi
    elif [ -z "${GITHUB_TOKEN:-}" ]; then
        err "Chưa cấu hình auth GitHub: đặt GITHUB_APP_* (khuyên dùng) hoặc GITHUB_TOKEN trong $LXC_RUNNER_CONFIG"
        exit 1
    fi
    if ! gh_auth_refresh; then
        err "Không lấy được token GitHub — kiểm tra cấu hình auth"
        exit 1
    fi
}

# ── Notifications (optional) ───────────────────────────────────────────────

notify() {
    local text="$1"
    info "$text"
    if [ -n "${SLACK_WEBHOOK_URL:-}" ]; then
        curl -fsS -m 15 -X POST -H 'Content-Type: application/json' \
            -d "$(jq -n --arg t "$text" '{text: $t}')" \
            "$SLACK_WEBHOOK_URL" > /dev/null || warn "Gửi Slack thất bại"
    fi
    if [ -n "${TELEGRAM_BOT_TOKEN:-}" ] && [ -n "${TELEGRAM_CHAT_ID:-}" ]; then
        curl -fsS -m 15 -X POST \
            "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
            --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
            --data-urlencode "text=${text}" > /dev/null || warn "Gửi Telegram thất bại"
    fi
}

# ── GitHub auth ────────────────────────────────────────────────────────────

GH_AUTH_TOKEN=""   # token dùng cho API (PAT hoặc installation token của App); không export
GH_AUTH_EXP=0      # epoch: làm mới installation token sau thời điểm này

_b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# JWT RS256 của App (sống 10 phút, lùi iat 60s phòng lệch giờ)
gh_app_jwt() {
    local now header payload sig
    now=$(date +%s)
    header=$(printf '{"alg":"RS256","typ":"JWT"}' | _b64url)
    payload=$(printf '{"iat":%d,"exp":%d,"iss":%d}' $((now - 60)) $((now + 540)) "$GITHUB_APP_ID" | _b64url)
    sig=$(printf '%s.%s' "$header" "$payload" |
        openssl dgst -sha256 -sign "$GITHUB_APP_PRIVATE_KEY_FILE" -binary | _b64url) || return 1
    [ -n "$sig" ] || return 1
    printf '%s.%s.%s' "$header" "$payload" "$sig"
}

# Đặt GH_AUTH_TOKEN. App: đổi JWT lấy installation token (sống 1 giờ), dùng lại tới
# phút thứ 50. Gọi ở shell chính để các subshell $(...) thừa hưởng token đã cache.
gh_auth_refresh() {
    local jwt resp
    if [ -z "${GITHUB_APP_ID:-}" ]; then
        GH_AUTH_TOKEN="${GITHUB_TOKEN:-}"
        [ -n "$GH_AUTH_TOKEN" ]
        return
    fi
    if [ -n "$GH_AUTH_TOKEN" ] && [ "$(date +%s)" -lt "$GH_AUTH_EXP" ]; then
        return 0
    fi
    jwt=$(gh_app_jwt) || { err "Không ký được JWT — kiểm tra private key"; return 1; }
    resp=$(curl -fsS -m 30 -X POST \
        -H "Accept: application/vnd.github+json" \
        -H "Authorization: Bearer ${jwt}" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        "https://api.github.com/app/installations/${GITHUB_APP_INSTALLATION_ID}/access_tokens") || {
        err "Đổi JWT lấy installation token thất bại (sai App ID / Installation ID / key, hoặc đồng hồ host lệch)"
        return 1
    }
    GH_AUTH_TOKEN=$(jq -r '.token // empty' <<< "$resp")
    [ -n "$GH_AUTH_TOKEN" ] || { err "GitHub không trả installation token"; return 1; }
    GH_AUTH_EXP=$(( $(date +%s) + 50 * 60 ))
}

# ── GitHub API ─────────────────────────────────────────────────────────────

# gh_api METHOD PATH [JSON_BODY] → prints response body, non-zero on HTTP error
gh_api() {
    local method="$1" path="$2" body="${3:-}"
    gh_auth_refresh || return 1
    local args=(-fsS -m 30 -X "$method"
        -H "Accept: application/vnd.github+json"
        -H "Authorization: Bearer ${GH_AUTH_TOKEN}"
        -H "X-GitHub-Api-Version: 2022-11-28")
    [ -n "$body" ] && args+=(-H "Content-Type: application/json" -d "$body")
    curl "${args[@]}" "https://api.github.com${path}"
}

# All org runners as a single JSON array (handles pagination).
# Gộp các trang qua stdin: --argjson với danh sách lớn vượt giới hạn 128 KB/đối số
# ("Argument list too long" khi org có vài trăm runner).
gh_list_runners() {
    local page=1 batch pages='' count
    while :; do
        batch=$(gh_api GET "/orgs/${ORGNAME}/actions/runners?per_page=100&page=${page}") || return 1
        count=$(jq '.runners | length' <<< "$batch") || return 1
        pages+="$batch"$'\n'
        [ "$count" -lt 100 ] && break
        page=$((page + 1))
    done
    jq -cs 'map(.runners) | add // []' <<< "$pages"
}

# Runner GitHub của một container: tên = hostname (1 runner/LXC, kiểu cũ) hoặc
# hostname-<số> (RUNNERS_PER_CT > 1). Dùng chung cho recycle và status.
JQ_CT_RUNNERS='def ct_runners($n): map(select(.name == $n or ((.name | ltrimstr($n + "-")) | test("^[0-9]+$"))));'

# ct_runners HOSTNAME RUNNERS_JSON → JSON array
ct_runners() {
    jq -c --arg n "$1" "$JQ_CT_RUNNERS"' ct_runners($n)' <<< "$2"
}

# ── Proxmox ────────────────────────────────────────────────────────────────

# Proxmox node name is the short hostname
pve_node() { hostname -s; }

# Runner containers on this node as JSON: [{vmid,name,status,lock,disk,maxdisk}]
# Containers tagged SKIP_TAG (Proxmox tags) are left out entirely.
pve_list_runner_cts() {
    pvesh get "/nodes/$(pve_node)/lxc" --output-format json |
        jq -c --arg re "$LXC_NAME_PATTERN" --arg tpl "$SOURCE_CONTAINER_ID" \
              --arg skip "${SKIP_TAG:-lxc-runner-skip}" '
            map(select((.name // "") | test($re)))
            | map(select((.vmid | tostring) != $tpl))
            | map(select((.tags // "") | split(";") | index($skip) | not))
            | map({vmid: (.vmid | tonumber), name, status, lock: (.lock // ""),
                   disk: (.disk // 0), maxdisk: (.maxdisk // 0)})
            | sort_by(.vmid)'
}

# Serialize template/clone/recycle so recycle never sees a half-cloned container.
# lock_or_wait: block until free; lock_or_skip: return 1 if busy.
LOCK_FILE="$LXC_RUNNER_STATE/lxc-runner.lock"
lock_or_wait() {
    mkdir -p "$LXC_RUNNER_STATE"
    exec 9> "$LOCK_FILE"
    flock 9
}
lock_or_skip() {
    mkdir -p "$LXC_RUNNER_STATE"
    exec 9> "$LOCK_FILE"
    flock -n 9
}

# Tiến trình con không thừa hưởng fd lock: umount/lvremove kẹt chờ I/O sống sót sau khi
# systemd giết lượt recycle và giữ lock, chặn mọi lượt sau (sự cố 2026-10-28). Container
# đang clone/xóa dở đã có lock của Proxmox (create/disk), recycle bỏ qua container bị lock.
pct()   { command pct "$@" 9>&-; }
pvesh() { command pvesh "$@" 9>&-; }

# Root filesystem usage in percent, measured inside the container
ct_disk_pct() {
    pct exec "$1" -- df -P / 2>/dev/null | awk 'NR==2 { sub("%", "", $5); print $5 }'
}

# True if the container holds a registered runner (skips templates/broken CTs).
# /root/actions-runner (1 runner/LXC) hoặc /root/actions-runner-<i> (RUNNERS_PER_CT > 1)
ct_has_runner() {
    pct exec "$1" -- bash -c 'ls /root/actions-runner*/.runner' > /dev/null 2>&1
}

# True if a job process is running inside the container
ct_job_running() {
    pct exec "$1" -- pgrep -f Runner.Worker > /dev/null 2>&1
}

ct_runner_service() {
    local action="$1" vmid="$2"
    # Resolve the unit file name: globs only match loaded units, a stopped one may be unloaded
    pct exec "$vmid" -- bash -c \
        "systemctl list-unit-files 'actions.runner.*' --no-legend | awk '{print \$1}' | xargs -r systemctl $action" \
        > /dev/null 2>&1
}
