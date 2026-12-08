#!/usr/bin/env bash

set -e

# Configuration variables
# Tất cả biến đọc từ env trước, fallback về giá trị mặc định
SOURCE_CONTAINER_ID="${SOURCE_CONTAINER_ID:-100}"
GITHUB_RUNNER_URL="${GITHUB_RUNNER_URL:-https://github.com/actions/runner/releases/download/v2.338.0/actions-runner-linux-x64-2.338.0.tar.gz}"
RUNNER_LABELS="${RUNNER_LABELS:-vn-gaqc-docker}"          # label chung cho mọi runner
# Label thêm cho đúng 1 runner mỗi LXC (runner số 1): mỗi LXC có runner thì có đúng 1 runner mang label này
VPN_RUNNER_LABEL="${VPN_RUNNER_LABEL:-vn-vpnqc-docker}"
RUNNER_GROUP="${RUNNER_GROUP:-VN-Team}"
ORGNAME="${ORGNAME:-Gravity-Global}"
# Optional resource overrides for the clone (empty = inherit from template)
PCT_CORES="${PCT_CORES:-}"
PCT_MEMORY="${PCT_MEMORY:-}"   # MiB
PCT_SWAP="${PCT_SWAP:-}"       # MiB
# Số runner trong mỗi container. 1 = kiểu cũ: /root/actions-runner, tên runner = hostname.
# >1: /root/actions-runner-<i>, tên runner = <hostname>-<i>, dùng chung CPU/RAM/disk/Docker.
RUNNERS_PER_CT="${RUNNERS_PER_CT:-1}"
CURRENT_DATE=$(date +%Y%m%d)

if ! [[ "$RUNNERS_PER_CT" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: RUNNERS_PER_CT phải là số nguyên dương: '$RUNNERS_PER_CT'" >&2
    exit 1
fi
# VPN_RUNNER_LABEL nằm trong RUNNER_LABELS thì mọi runner đều mang nó, không còn "đúng 1 runner mỗi LXC"
if [[ ",${RUNNER_LABELS}," == *",${VPN_RUNNER_LABEL},"* ]]; then
    echo "ERROR: VPN_RUNNER_LABEL '${VPN_RUNNER_LABEL}' không được nằm trong RUNNER_LABELS '${RUNNER_LABELS}'" >&2
    exit 1
fi

# Get GitHub token
# Nếu chạy unattended (từ service/cron): bắt buộc GITHUB_TOKEN phải có trong env
# Nếu chạy tay: hỏi nếu chưa có
if [ -z "$GITHUB_TOKEN" ]; then
    if [ -t 0 ]; then
        # Có terminal → hỏi người dùng
        read -rsp "Enter github token: " GITHUB_TOKEN
        echo
    else
        # Không có terminal (service/cron) → exit ngay, không treo
        echo "ERROR: GITHUB_TOKEN chưa được đặt. Thêm vào .env hoặc export trước khi chạy." >&2
        exit 1
    fi
fi

# pct exec (lxc-attach) giữ environment của host: không để token (admin:org) và biến của
# lxc-runner lọt vào lệnh chạy trong container. Giá trị vẫn dùng được trong script này.
export -n GITHUB_TOKEN DRY_RUN SLACK_WEBHOOK_URL TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID

# Set organization URLs
RUNNER_URL="https://github.com/${ORGNAME}"
API_URL="https://api.github.com/orgs/${ORGNAME}/actions/runners/registration-token"

log() {
  local text="$1"
  echo -e "\033[33m$text\033[0m"
}

# pct start đôi khi lỗi khi host bận ("failed to connect to monitor socket"): thử tối đa 3 lần
start_ct() {
    local id="$1" attempt
    for attempt in 1 2 3; do
        pct start "$id" && return 0
        sleep 5
        pct status "$id" | grep -q running && return 0
        log "-- pct start $id lỗi, thử lại sau 10s ($attempt/3)"
        sleep 10
    done
    log "ERROR: Không start được container $id — xem: journalctl -u pve-container@$id; pct start $id --debug"
    return 1
}

sanitize_container_config() {
    local container_id="$1"
    local container_config="/etc/pve/lxc/${container_id}.conf"

    if [ ! -f "$container_config" ]; then
        return
    fi

    # Remove deprecated/overriding keys from older templates.
    sed -i '/^lxc\.cgroup\.devices\.allow:/d' "$container_config"
    sed -i '/^lxc\.apparmor\.profile:/d' "$container_config"

    if ! grep -q '^lxc.cgroup2.devices.allow: a$' "$container_config"; then
        echo "lxc.cgroup2.devices.allow: a" >> "$container_config"
    fi
}

log "-- Cloning GitHub Actions runner from template container ID: ${SOURCE_CONTAINER_ID}"
log "-- Setting up runner for Organization: ${ORGNAME}"
log "-- Using runner labels: ${RUNNER_LABELS} (+${VPN_RUNNER_LABEL} on runner 1 only)"
log "-- Using runner group: ${RUNNER_GROUP}"
log "-- Date: ${CURRENT_DATE}"

# Check if source container exists
if ! pct status $SOURCE_CONTAINER_ID >/dev/null 2>&1; then
    log "ERROR: Source container ID ${SOURCE_CONTAINER_ID} does not exist!"
    log "Please make sure you have run the master script first to create the template."
    exit 1
fi

log "-- Sanitizing source container config ${SOURCE_CONTAINER_ID}"
sanitize_container_config $SOURCE_CONTAINER_ID

# Get next available container ID
NEW_PCTID=$(pvesh get /cluster/nextid)
GITHUB_RUNNER_FILE=$(basename $GITHUB_RUNNER_URL)   # dùng làm tên file bên trong container
CT_HOSTNAME=github-runner-${NEW_PCTID}-${CURRENT_DATE}
# Ghi vào container để `recycle` (FORCE_UPDATE) biết container clone từ template nào
TEMPLATE_TAG="${SOURCE_CONTAINER_ID}:$(pct config $SOURCE_CONTAINER_ID | awk '/^hostname:/ {print $2}')"

log "-- Cloning container ${SOURCE_CONTAINER_ID} to new container ID: ${NEW_PCTID}"

# Stop source container if running (remember its state to restore it later)
SOURCE_WAS_RUNNING=false
if pct status $SOURCE_CONTAINER_ID | grep -q "running"; then
    SOURCE_WAS_RUNNING=true
    log "-- Stopping source container ${SOURCE_CONTAINER_ID}"
    pct stop $SOURCE_CONTAINER_ID
fi

# Clone the container
log "-- Cloning container..."
pct clone $SOURCE_CONTAINER_ID $NEW_PCTID \
    -hostname ${CT_HOSTNAME} \
    -full 1

# Configure the cloned container
log "-- Configuring cloned container ${NEW_PCTID}"

# Note: Container config (/etc/pve/lxc/${NEW_PCTID}.conf) is automatically copied from source
# This includes Docker support, TUN/TAP devices, and all LXC configurations
log "-- Container config automatically inherited from template (ID: ${SOURCE_CONTAINER_ID})"

log "-- Sanitizing cloned container config ${NEW_PCTID}"
sanitize_container_config $NEW_PCTID

# Update hostname in container
pct set $NEW_PCTID --hostname ${CT_HOSTNAME}

# Apply resource overrides if provided
[ -n "$PCT_CORES" ] && pct set $NEW_PCTID --cores $PCT_CORES
[ -n "$PCT_MEMORY" ] && pct set $NEW_PCTID --memory $PCT_MEMORY
[ -n "$PCT_SWAP" ] && pct set $NEW_PCTID --swap $PCT_SWAP

# Start the new container
log "-- Starting new container ${NEW_PCTID}"
start_ct $NEW_PCTID || exit 1

# Wait for network/DNS (DHCP) instead of a fixed sleep
log "-- Waiting for container network"
for i in $(seq 1 30); do
    if pct exec $NEW_PCTID -- getent hosts api.github.com > /dev/null 2>&1; then
        break
    fi
    if [ "$i" -eq 30 ]; then
        log "ERROR: Container $NEW_PCTID has no network after 60s"
        exit 1
    fi
    sleep 2
done

# Reset machine ID to avoid conflicts; lock root password (templates built
# by older master.sh had an empty root password)
log "-- Resetting machine ID"
pct exec $NEW_PCTID -- bash -c "rm -f /etc/machine-id /var/lib/dbus/machine-id && \
    systemd-machine-id-setup && \
    dbus-uuidgen --ensure && \
    passwd -l root"

# Get runner installation token
log "-- Getting runner installation token"
log "-- Using API URL: $API_URL"
RES=$(curl -q -L \
  -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer $GITHUB_TOKEN" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  $API_URL)

RUNNER_TOKEN=$(echo $RES | grep -o '"token": "[^"]*' | grep -o '[^"]*$')

if [ -z "$RUNNER_TOKEN" ]; then
    # No token in the response, so it is safe to print for debugging
    echo "API Response: $RES"
    log "ERROR: Failed to get runner token. Please check your token and organization name."
    log "Make sure your token has admin:org permission for organization runners."
    exit 1
fi

# Add locale settings to container's .bashrc
pct exec $NEW_PCTID -- bash -c "echo 'export LANG=en_US.UTF-8' >> /root/.bashrc"
pct exec $NEW_PCTID -- bash -c "echo 'export LC_ALL=en_US.UTF-8' >> /root/.bashrc"

# Verify AWS CLI installation and ensure it's in PATH for runner sessions
log "-- Verifying AWS CLI installation"
pct exec $NEW_PCTID -- bash -c "which aws && aws --version || echo 'AWS CLI installation failed!'"
pct exec $NEW_PCTID -- bash -c "ln -sf /usr/local/bin/aws /usr/bin/aws"
pct exec $NEW_PCTID -- bash -c "ln -sf /usr/local/bin/aws_completer /usr/bin/aws_completer"

# Install GitHub Actions runner(s) — tarball already pre-downloaded in template (master.sh)
TARBALL=/root/actions-runner/${GITHUB_RUNNER_FILE}
pct exec $NEW_PCTID -- bash -c "
    set -e
    if [ ! -f ${TARBALL} ]; then
        echo '⚠️  Tarball not found in template, downloading fallback...'
        mkdir -p /root/actions-runner
        curl -fsSL -o ${TARBALL} -L ${GITHUB_RUNNER_URL}
    fi
"

RUNNER_NAMES=()
for i in $(seq 1 "$RUNNERS_PER_CT"); do
    if [ "$RUNNERS_PER_CT" -eq 1 ]; then
        RUNNER_DIR=/root/actions-runner
        RUNNER_NAME=${CT_HOSTNAME}
    else
        RUNNER_DIR=/root/actions-runner-${i}
        RUNNER_NAME=${CT_HOSTNAME}-${i}
    fi
    RUNNER_NAMES+=("$RUNNER_NAME")
    if [ "$i" -eq 1 ]; then
        LABELS="${RUNNER_LABELS},${VPN_RUNNER_LABEL}"
    else
        LABELS="${RUNNER_LABELS}"
    fi
    log "-- Installing GitHub Actions runner ${i}/${RUNNERS_PER_CT}: ${RUNNER_NAME} (${RUNNER_DIR}) labels: ${LABELS}"
    pct exec $NEW_PCTID -- bash -c "
        set -e
        export LANG=en_US.UTF-8
        export LC_ALL=en_US.UTF-8
        mkdir -p ${RUNNER_DIR}
        cd ${RUNNER_DIR}
        tar xzf ${TARBALL}

        echo '⚙️  Configuring runner...'
        # --replace: a freed VMID can be reused on the same day, giving the same runner
        # name as a destroyed container whose GitHub registration may still exist
        RUNNER_ALLOW_RUNASROOT=1 ./config.sh --unattended --replace \
            --url ${RUNNER_URL} \
            --token ${RUNNER_TOKEN} \
            --name ${RUNNER_NAME} \
            --labels ${LABELS} \
            --runnergroup '${RUNNER_GROUP}'

        # svc.sh install enables the unit and writes its name to .service
        ./svc.sh install root
        SVC=\$(cat .service)
        # AWS CLI (/usr/local/bin) in PATH for jobs
        mkdir -p /etc/systemd/system/\${SVC}.d
        printf '[Service]\nEnvironment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n' \
            > /etc/systemd/system/\${SVC}.d/path.conf
        # Unit của svc.sh không tự khởi động lại: runner chết là nằm im tới khi reboot.
        # systemctl stop (recycle drain, svc.sh stop) vẫn dừng hẳn.
        printf '[Service]\nRestart=always\nRestartSec=30\n' > /etc/systemd/system/\${SVC}.d/restart.conf
        systemctl daemon-reload
        systemctl restart \${SVC}
        echo '✅ Runner installed and started'
    "
done

pct exec $NEW_PCTID -- bash -c "rm -f ${TARBALL}; \
    printf 'TEMPLATE=%s\nRUNNERS=%s\nCORES=%s\nMEMORY=%s\nCLONED_AT=%s\n' \
        '${TEMPLATE_TAG}' '${RUNNERS_PER_CT}' '${PCT_CORES}' '${PCT_MEMORY}' '$(date +%s)' > /etc/lxc-runner-ct.env"

# Enable auto-start for the container
log "-- Enabling auto-start for container $NEW_PCTID"
pct set $NEW_PCTID --onboot 1

# Restart source container only if it was running before the clone
if [ "$SOURCE_WAS_RUNNING" = true ] && pct status $SOURCE_CONTAINER_ID | grep -q "stopped"; then
    log "-- Restarting source container ${SOURCE_CONTAINER_ID}"
    # Runner mới đã đăng ký xong: lỗi start template không được làm hỏng lần clone này
    start_ct $SOURCE_CONTAINER_ID || log "WARN: template ${SOURCE_CONTAINER_ID} chưa start lại được — clone vẫn dùng được khi template tắt"
fi

log "-- Setup completed successfully!"
log "-- Container ID: $NEW_PCTID is now running GitHub Actions runner for $ORGNAME"
log "-- Runner name(s): ${RUNNER_NAMES[*]}"
log "-- Runner labels: ${RUNNER_LABELS} (+${VPN_RUNNER_LABEL} on ${RUNNER_NAMES[0]})"
log "-- Runner group: ${RUNNER_GROUP}"
log "-- Auto-start enabled: Container will start automatically when Proxmox boots"
if [ "$SOURCE_WAS_RUNNING" = true ]; then
    log "-- Source container ${SOURCE_CONTAINER_ID} has been restarted"
fi

# Machine-readable result for callers (lxc-runner clone/recycle)
echo "NEW_PCTID=${NEW_PCTID}"
