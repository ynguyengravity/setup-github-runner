#!/usr/bin/env bash

set -e

# Tất cả biến đọc từ env trước (vd. /etc/lxc-runner/lxc-runner.env), fallback về giá trị mặc định
GITHUB_RUNNER_URL="${GITHUB_RUNNER_URL:-https://github.com/actions/runner/releases/download/v2.338.0/actions-runner-linux-x64-2.338.0.tar.gz}"
TEMPL_URL="${TEMPL_URL:-http://download.proxmox.com/images/system/ubuntu-24.04-standard_24.04-2_amd64.tar.zst}"
PCTSIZE="${PCTSIZE:-30G}"
# Container resources. Host RAM is heavily overcommitted, keep these modest.
PCT_CORES="${PCT_CORES:-6}"
PCT_MEMORY="${PCT_MEMORY:-16384}"   # MiB
PCT_SWAP="${PCT_SWAP:-4096}"        # MiB
PCT_STORAGE="${PCT_STORAGE:-local-lvm2}"
PCT_BRIDGE="${PCT_BRIDGE:-vmbr1}"
RUNNER_LABELS="${RUNNER_LABELS:-vn-gaqc-docker,test-setup}"
# RUNNER_LABELS="test-playwright"
RUNNER_GROUP="${RUNNER_GROUP:-VN-Team}"
ORGNAME="${ORGNAME:-Gravity-Global}"
CURRENT_DATE=$(date +%Y%m%d)

# pct exec (lxc-attach) giữ environment của host: không để token/DRY_RUN của lxc-runner
# lọt vào container (get.docker.com coi DRY_RUN khác rỗng là chạy thử, không cài gì)
export -n GITHUB_TOKEN DRY_RUN SLACK_WEBHOOK_URL TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID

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

log "-- Using Ubuntu 24.04 LTS (Noble Numbat) template - supported until 2029"
log "-- Setting up runner for Organization: ${ORGNAME}"
log "-- Using runner labels: ${RUNNER_LABELS}"
log "-- Using runner group: ${RUNNER_GROUP}"
log "-- Resources: ${PCT_CORES} cores, ${PCT_MEMORY} MiB RAM, ${PCT_SWAP} MiB swap"
log "-- Date: ${CURRENT_DATE}"

# Không cần hỏi IP và Gateway khi sử dụng DHCP
# read -e -p "Container Address IP (CIDR format): " -i "192.168.0.123/24" IP_ADDR
# read -e -p "Container Gateway IP: " -i "192.168.0.1" GATEWAY

TEMPL_FILE=$(basename $TEMPL_URL)
GITHUB_RUNNER_FILE=$(basename $GITHUB_RUNNER_URL)
PCTID=$(pvesh get /cluster/nextid)

if [ -f "$TEMPL_FILE" ]; then
    log "-- Template $TEMPL_FILE already exists, skipping download."
else
    log "-- Downloading $TEMPL_FILE template..."
    curl -fL -C - -o $TEMPL_FILE $TEMPL_URL
fi

_download_runner() {
    log "-- Downloading GitHub runner $GITHUB_RUNNER_FILE..."
    curl -f -o $GITHUB_RUNNER_FILE -L $GITHUB_RUNNER_URL
}

if [ -f "$GITHUB_RUNNER_FILE" ]; then
    if tar tzf $GITHUB_RUNNER_FILE > /dev/null 2>&1; then
        log "-- GitHub runner $GITHUB_RUNNER_FILE already exists and is valid, skipping download."
    else
        log "-- GitHub runner file is corrupted, re-downloading..."
        rm -f $GITHUB_RUNNER_FILE
        _download_runner
    fi
else
    _download_runner
fi

log "-- Creating LXC container with ID:$PCTID"
pct create $PCTID $TEMPL_FILE \
    -arch amd64 \
    -ostype ubuntu \
    -hostname github-runner-${PCTID}-${CURRENT_DATE} \
    -cores $PCT_CORES \
    -memory $PCT_MEMORY \
    -swap $PCT_SWAP \
    -storage $PCT_STORAGE \
    -features nesting=1,keyctl=1 \
    -unprivileged 0 \
    -net0 name=eth0,bridge=$PCT_BRIDGE,ip=dhcp,firewall=1,type=veth

log "-- Resizing container to $PCTSIZE"
pct resize $PCTID rootfs $PCTSIZE

# Configure LXC for Docker - direct file edit approach
log "-- Configuring LXC container for Docker compatibility"
# Directly editing the container config file
CONTAINER_CONFIG="/etc/pve/lxc/${PCTID}.conf"
echo "# Docker support configuration" >> $CONTAINER_CONFIG
echo "lxc.cgroup2.devices.allow: a" >> $CONTAINER_CONFIG
echo "lxc.cap.drop: " >> $CONTAINER_CONFIG

# Enable TUN/TAP for OpenVPN
log "-- Enabling TUN/TAP devices for OpenVPN"
echo "# TUN/TAP device support" >> $CONTAINER_CONFIG
echo "lxc.cgroup2.devices.allow: c 10:200 rwm" >> $CONTAINER_CONFIG
echo "lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file" >> $CONTAINER_CONFIG

log "-- Starting container"
start_ct $PCTID || exit 1

# Wait for network/DNS (DHCP) instead of a fixed sleep
log "-- Waiting for container network"
for i in $(seq 1 30); do
    if pct exec $PCTID -- getent hosts archive.ubuntu.com > /dev/null 2>&1; then
        break
    fi
    if [ "$i" -eq 30 ]; then
        log "ERROR: Container $PCTID has no network after 60s"
        exit 1
    fi
    sleep 2
done

# Create TUN device if it doesn't exist
log "-- Setting up TUN device"
pct exec $PCTID -- bash -c "mkdir -p /dev/net && \
    mknod /dev/net/tun c 10 200 || true && \
    chmod 600 /dev/net/tun"

log "-- Configure locale settings"
pct exec $PCTID -- bash -c "apt update -y && \
    apt install -y locales && \
    locale-gen en_US.UTF-8 && \
    update-locale LANG=en_US.UTF-8 LANGUAGE=en_US LC_ALL=en_US.UTF-8"

log "-- Running updates and installing base packages"
pct exec $PCTID -- bash -c "export DEBIAN_FRONTEND=noninteractive && \
    export LANG=en_US.UTF-8 && \
    export LC_ALL=en_US.UTF-8 && \
    apt update -y && \
    apt install -y git curl software-properties-common apt-transport-https ca-certificates gnupg lsb-release && \
    passwd -l root"
# Root password is locked (privileged container): use 'pct enter <id>' from the Proxmox host for shell access

# Install browsers (Edge, Chrome, Firefox) - LXC compatible approach
log "-- Installing browsers (Edge, Chrome, Firefox) - LXC compatible approach"
pct exec $PCTID -- bash -c '
set -e
export DEBIAN_FRONTEND=noninteractive
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8

# Chrome (modern signed-by approach, no deprecated apt-key)
if ! command -v google-chrome > /dev/null; then
  echo "Installing Google Chrome..."
  curl -fsSL https://dl.google.com/linux/linux_signing_key.pub | \
    gpg --dearmor -o /usr/share/keyrings/google-chrome.gpg
  echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] http://dl.google.com/linux/chrome/deb/ stable main" \
    > /etc/apt/sources.list.d/google-chrome.list
fi

# Edge
if ! command -v microsoft-edge > /dev/null; then
  echo "Installing Microsoft Edge..."
  rm -f /usr/share/keyrings/microsoft-edge.gpg
  curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o /usr/share/keyrings/microsoft-edge.gpg
  echo "deb [arch=amd64 signed-by=/usr/share/keyrings/microsoft-edge.gpg] https://packages.microsoft.com/repos/edge stable main" > /etc/apt/sources.list.d/microsoft-edge.list
fi

# Firefox (non-snap only)
if ! command -v firefox > /dev/null || snap list | grep -q firefox; then
  echo "Installing Firefox from PPA..."
  # Không dùng add-apt-repository: gọi Launchpad không timeout, từng treo cả build (2026-10-28).
  # Lấy key qua đúng API nó dùng, có timeout + retry; lỗi thì dừng build thay vì treo.
  rm -f /tmp/mozillateam.json
  for i in 1 2 3; do
    curl -fsS --connect-timeout 15 --max-time 60 -o /tmp/mozillateam.json \
      "https://api.launchpad.net/devel/~mozillateam/+archive/ubuntu/ppa?ws.op=getSigningKeyData" && break
    echo "  Launchpad lỗi, thử lại sau 10s ($i/3)..."
    sleep 10
  done
  [ -s /tmp/mozillateam.json ] || { echo "❌ Không lấy được key PPA mozillateam từ Launchpad"; exit 1; }
  python3 -c "import json,sys; sys.stdout.write(json.load(sys.stdin))" < /tmp/mozillateam.json |
    gpg --dearmor --yes -o /usr/share/keyrings/mozillateam.gpg
  [ -s /usr/share/keyrings/mozillateam.gpg ] || { echo "❌ Key PPA mozillateam rỗng / sai định dạng"; exit 1; }
  rm -f /tmp/mozillateam.json
  . /etc/os-release
  echo "deb [signed-by=/usr/share/keyrings/mozillateam.gpg] https://ppa.launchpadcontent.net/mozillateam/ppa/ubuntu ${VERSION_CODENAME} main" \
    > /etc/apt/sources.list.d/mozillateam-ppa.list
  echo "Package: firefox*
Pin: release o=LP-PPA-mozillateam
Pin-Priority: 1001" > /etc/apt/preferences.d/mozillateam-firefox
fi

apt update -y
# Ubuntu 24.04: libasound2 → libasound2t64, libgtk-3-0 → libgtk-3-0t64
apt install -y google-chrome-stable microsoft-edge-stable firefox xvfb libxss1 libasound2t64 libgtk-3-0t64 libnss3 libdrm2 libgbm1 libxshmfence1

echo "✅ Browsers installed"
'


# Verify browser installations
log "-- Verifying browser installations"
pct exec $PCTID -- bash -c "echo 'Checking Firefox...' && firefox --version || echo 'Firefox not found'"
pct exec $PCTID -- bash -c "echo 'Checking Chrome...' && google-chrome --version || echo 'Chrome not found'"
pct exec $PCTID -- bash -c "echo 'Checking Edge...' && microsoft-edge --version || echo 'Edge not found'"

# Clean up duplicate repository entries
log "-- Cleaning up duplicate repository entries"
pct exec $PCTID -- bash -c "rm -f /etc/apt/sources.list.d/google.list || true"

# Install Node.js
log "-- Installing Node.js"
pct exec $PCTID -- bash -c '
set -e
export DEBIAN_FRONTEND=noninteractive
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8

# Install Node.js using NodeSource repository
curl -fsSL https://deb.nodesource.com/setup_24.x | bash -
apt-get install -y nodejs

# Verify Node.js installation
node --version
npm --version

echo "✅ Node.js installed"
'

# Install Playwright
log "-- Installing Playwright and browser dependencies"
pct exec $PCTID -- bash -c '
set -e
export DEBIAN_FRONTEND=noninteractive
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8

# Install Playwright globally
npm install -g playwright

# Install system-level OS dependencies
npx playwright install-deps

# Download Playwright browsers — try mirrors in order, stop on first success
PLAYWRIGHT_MIRRORS=(
    ""                                                      # 1. Default CDN (playwright.azureedge.net)
    "https://npmmirror.com/mirrors/playwright"             # 2. npmmirror (Asia-friendly)
    "https://registry.npmmirror.com/-/binary/playwright"   # 3. npmmirror alternate path
)

PLAYWRIGHT_INSTALLED=false
for mirror in "${PLAYWRIGHT_MIRRORS[@]}"; do
    if [ -z "$mirror" ]; then
        label="default CDN"
        cmd="npx playwright install"
    else
        label="$mirror"
        cmd="PLAYWRIGHT_DOWNLOAD_HOST=$mirror npx playwright install"
    fi

    echo "⏳ Trying Playwright download from: $label (timeout 180s)..."
    if timeout 180 bash -c "$cmd"; then
        echo "✅ Playwright browsers downloaded from: $label"
        PLAYWRIGHT_INSTALLED=true
        break
    else
        echo "⚠️  Failed or timed out: $label — trying next mirror..."
    fi
done

if [ "$PLAYWRIGHT_INSTALLED" = false ]; then
    echo "❌ All Playwright mirrors failed!"
    exit 1
fi

# Verify
npx playwright --version
echo "✅ Playwright installed"
'

# Install OpenVPN
log "-- Installing OpenVPN"
pct exec $PCTID -- bash -c "export DEBIAN_FRONTEND=noninteractive && \
    export LANG=en_US.UTF-8 && \
    export LC_ALL=en_US.UTF-8 && \
    apt update -y && \
    apt install -y openvpn openvpn-systemd-resolved resolvconf net-tools iptables iproute2 && \
    systemctl enable openvpn"

# Verify TUN device is working
log "-- Verifying TUN device"
pct exec $PCTID -- bash -c "ls -la /dev/net/tun && \
    cat /dev/net/tun || echo 'TUN device exists but cannot be read (this is normal)'"

#install docker
log "-- Installing docker"
# Tải script ra file trước: 'curl | sh' trả về 0 khi curl lỗi (sh nhận input rỗng)
pct exec $PCTID -- bash -c "export LANG=en_US.UTF-8 && \
    export LC_ALL=en_US.UTF-8 && \
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh && \
    env -u DRY_RUN sh /tmp/get-docker.sh && \
    rm -f /tmp/get-docker.sh && \
    command -v docker"

# Configure Docker to work properly in LXC
log "-- Configuring Docker for LXC environment"
pct exec $PCTID -- bash -c "mkdir -p /etc/docker"
# Không đặt "iptables":false: khi đó Docker không tạo luật MASQUERADE → container trên mạng bridge
# (job `container:`, mạng github_network_*, docker build) không ra được internet (✅ 2026-11-06, CONTEXT.md mục 9)
pct exec $PCTID -- bash -c "echo '{\"storage-driver\":\"overlay2\"}' > /etc/docker/daemon.json"

# Create systemd override for Docker
pct exec $PCTID -- bash -c "mkdir -p /etc/systemd/system/docker.service.d/"
pct exec $PCTID -- bash -c "echo '[Service]' > /etc/systemd/system/docker.service.d/override.conf"
pct exec $PCTID -- bash -c "echo 'ExecStart=' >> /etc/systemd/system/docker.service.d/override.conf"
pct exec $PCTID -- bash -c "echo 'ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock' >> /etc/systemd/system/docker.service.d/override.conf"

# Remove AppArmor to prevent Docker issues
pct exec $PCTID -- bash -c "apt-get update && apt-get install -y apparmor-utils"
pct exec $PCTID -- bash -c "systemctl disable apparmor"
pct exec $PCTID -- bash -c "systemctl stop apparmor"

# Restart Docker with the new configuration
pct exec $PCTID -- bash -c "systemctl daemon-reload"
pct exec $PCTID -- bash -c "systemctl restart docker"
pct exec $PCTID -- bash -c "docker run --rm hello-world || echo 'Docker test failed, but continuing...'"

# Container trên mạng bridge phải ra được internet (NAT). Lỗi → dừng build template.
log "-- Checking Docker bridge networking (NAT)"
pct exec $PCTID -- bash -c '
    set -e
    IMG=curlimages/curl:8.10.1
    NET=lxc-nat-check
    docker pull -q "$IMG" > /dev/null
    docker network create "$NET" > /dev/null
    trap "docker network rm $NET > /dev/null 2>&1 || true; docker rmi $IMG > /dev/null 2>&1 || true" EXIT
    for net in bridge "$NET"; do
        for url in https://github.com https://registry.npmjs.org; do
            docker run --rm --network "$net" "$IMG" -fsS -m 20 --retry 2 --retry-all-errors -o /dev/null \
                -w "   $net  %{http_code}  connect=%{time_connect}s  $url\n" "$url" ||
                { echo "❌ Container trên mạng $net không gọi được $url (NAT?)"; exit 1; }
        done
    done
    iptables -t nat -S POSTROUTING | grep -q MASQUERADE ||
        { echo "❌ Không có luật MASQUERADE trong iptables -t nat"; exit 1; }
    echo "✅ Docker bridge NAT OK"
'

# Install AWS CLI
log "-- Installing AWS CLI"
pct exec $PCTID -- bash -c "export LANG=en_US.UTF-8 && \
    export LC_ALL=en_US.UTF-8 && \
    apt-get update && \
    apt-get install -y unzip && \
    curl 'https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip' -o 'awscliv2.zip' && \
    unzip awscliv2.zip && \
    ./aws/install && \
    rm -rf awscliv2.zip aws && \
    ln -sf /usr/local/bin/aws /usr/bin/aws && \
    ln -sf /usr/local/bin/aws_completer /usr/bin/aws_completer && \
    aws --version"

# =================================
log "-- Installing upgrade"
pct exec $PCTID -- bash -c "
    set -e

    export LANG=en_US.UTF-8
    export LC_ALL=en_US.UTF-8

    echo '==> Updating package list'
    apt update

    echo '==> Upgrading packages'
    DEBIAN_FRONTEND=noninteractive apt upgrade -y

    echo '==> Cleaning unused packages'
    apt autoremove -y
    apt autoclean -y

    echo '==> Upgrade completed successfully'
"
# =================================
# Pre-download GitHub Actions runner inside the container (so clone.sh can reuse it)
log "-- Pre-downloading GitHub Actions runner inside container"
pct exec $PCTID -- bash -c "
    set -e
    mkdir -p /root/actions-runner
    cd /root/actions-runner
    echo '⏳ Downloading GitHub Actions runner...'
    curl -fsSL -o ${GITHUB_RUNNER_FILE} -L ${GITHUB_RUNNER_URL}
    echo '✅ Runner tarball ready at /root/actions-runner/${GITHUB_RUNNER_FILE}'
"

# =================================
log "-- Restarting container"
# reboot = stop + start; phần start có thể lỗi như trên → kiểm tra và start lại nếu cần
pct reboot $PCTID || true
sleep 5
pct status $PCTID | grep -q running || start_ct $PCTID || exit 1

log "-- Template ready: container ID ${PCTID}"
log "-- Set SOURCE_CONTAINER_ID=${PCTID} before cloning runners from it"
echo "TEMPLATE_PCTID=${PCTID}"

# log "-- Installing runner"
# pct exec $PCTID -- bash -c "export LANG=en_US.UTF-8 && \
#     export LC_ALL=en_US.UTF-8 && \
#     mkdir actions-runner && cd actions-runner && \
#     curl -o $GITHUB_RUNNER_FILE -L $GITHUB_RUNNER_URL && \
#     tar xzf $GITHUB_RUNNER_FILE && \
#     RUNNER_ALLOW_RUNASROOT=1 ./config.sh --unattended \
#     --url $RUNNER_URL \
#     --token $RUNNER_TOKEN \
#     --name github-runner-${PCTID}-${CURRENT_DATE} \
#     --labels $RUNNER_LABELS \
#     --runnergroup \"$RUNNER_GROUP\" && \
#     ./svc.sh install root && \
#     ./svc.sh start"

# # Configure runner service to start automatically on boot
# log "-- Configuring runner service to start automatically on boot"
# pct exec $PCTID -- bash -c "systemctl enable actions.runner.${ORGNAME}.github-runner-${PCTID}-${CURRENT_DATE}.service"

# # Add locale settings to container's .bashrc
# pct exec $PCTID -- bash -c "echo 'export LANG=en_US.UTF-8' >> /root/.bashrc"
# pct exec $PCTID -- bash -c "echo 'export LC_ALL=en_US.UTF-8' >> /root/.bashrc"

# # Verify AWS CLI installation and ensure it's in PATH for runner sessions
# log "-- Verifying AWS CLI installation"
# pct exec $PCTID -- bash -c "which aws && aws --version || echo 'AWS CLI installation failed!'"
# pct exec $PCTID -- bash -c "echo 'Ensuring AWS CLI is in PATH...'"
# pct exec $PCTID -- bash -c "ln -sf /usr/local/bin/aws /usr/bin/aws"
# pct exec $PCTID -- bash -c "ln -sf /usr/local/bin/aws_completer /usr/bin/aws_completer"

# # Add AWS CLI to GitHub Actions runner service environment
# log "-- Adding AWS CLI to GitHub Actions runner service environment"
# pct exec $PCTID -- bash -c "mkdir -p /etc/systemd/system/actions.runner.${ORGNAME}.github-runner-${PCTID}-${CURRENT_DATE}.service.d/"
# pct exec $PCTID -- bash -c "echo '[Service]' > /etc/systemd/system/actions.runner.${ORGNAME}.github-runner-${PCTID}-${CURRENT_DATE}.service.d/path.conf"
# pct exec $PCTID -- bash -c "echo 'Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' >> /etc/systemd/system/actions.runner.${ORGNAME}.github-runner-${PCTID}-${CURRENT_DATE}.service.d/path.conf"
# pct exec $PCTID -- bash -c "systemctl daemon-reload"
# pct exec $PCTID -- bash -c "systemctl restart actions.runner.${ORGNAME}.github-runner-${PCTID}-${CURRENT_DATE}.service || true"

# # Enable auto-start for the container
# log "-- Enabling auto-start for container $PCTID"
# pct set $PCTID --onboot 1

# log "-- Setup completed successfully!"
# log "-- Container ID: $PCTID is now running GitHub Actions runner for $ORGNAME"
# log "-- Runner name: github-runner-${PCTID}-${CURRENT_DATE}"
# log "-- Runner labels: ${RUNNER_LABELS}"
# log "-- Runner group: ${RUNNER_GROUP}"
# log "-- Auto-start enabled: Container will start automatically when Proxmox boots"

# # rm $TEMPL_FILE