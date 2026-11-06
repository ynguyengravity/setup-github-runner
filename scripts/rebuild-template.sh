#!/usr/bin/env bash
# Tạo lại template LXC an toàn rồi bật lại timer recycle.
# Chạy trên Proxmox host, trong tmux:  bash /root/rebuild-template.sh
# Lỗi ở bất kỳ bước nào → dừng, GIỮ timer tắt (không có template thì timer có thể xóa LXC tắt mà không clone thay được).

set -uo pipefail

CONFIG=/etc/lxc-runner/lxc-runner.env
LOG=/root/template-build-$(date +%Y%m%d-%H%M%S).log
ONLINE_WAIT=180

step() { echo; echo "==== $*"; }
die()  { echo; echo "❌ $*"; echo "   Timer lxc-runner-recycle VẪN TẮT. Sửa lỗi rồi chạy lại script."; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Cần chạy bằng root"
command -v lxc-runner > /dev/null || die "Chưa cài lxc-runner-tools"
[ -r "$CONFIG" ] || die "Không đọc được $CONFIG"

# shellcheck source=/dev/null
source /usr/lib/lxc-runner/common.sh
load_config
PCTSIZE="${PCTSIZE:-30G}"
PCT_STORAGE="${PCT_STORAGE:-local-lvm2}"
OLD="$SOURCE_CONTAINER_ID"

# ── 1. Tạm dừng timer, chờ lượt recycle đang chạy xong ─────────────────────
step "1. Tạm dừng timer recycle"
systemctl stop lxc-runner-recycle.timer
while systemctl is-active --quiet lxc-runner-recycle.service; do
    echo "   recycle đang chạy — chờ 10s..."; sleep 10
done
echo "   Timer đã dừng, không còn recycle chạy."

# ── 2. Kiểm tra trước khi build ────────────────────────────────────────────
step "2. Kiểm tra trước"
echo "   lxc-runner $(lxc-runner version) · template hiện tại SOURCE_CONTAINER_ID=$OLD"
echo "   Cấu hình template mới: ${PCT_CORES:-?} core, ${PCT_MEMORY:-?} MiB RAM, ${PCT_SWAP:-?} MiB swap, $PCTSIZE trên $PCT_STORAGE"

if pct status "$OLD" > /dev/null 2>&1; then
    echo "   ⚠️ Template cũ $OLD vẫn tồn tại — sẽ build template mới bên cạnh, KHÔNG tự xóa cái cũ."
    OLD_EXISTS=1
else
    echo "   Template cũ $OLD không còn — build mới."
    OLD_EXISTS=0
fi

[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = "yes" ] ||
    echo "   ⚠️ Đồng hồ host chưa báo NTP synchronized (GitHub App JWT cần giờ đúng)"

( require_token ) > /dev/null 2>&1 || die "Auth GitHub lỗi (App/PAT) — kiểm tra $CONFIG"
echo "   Auth GitHub OK"

avail=$(pvesh get "/nodes/$(hostname -s)/storage/${PCT_STORAGE}/status" --output-format json | jq '.avail // 0 | floor')
if [[ "$PCTSIZE" =~ ^([0-9]+)G$ ]]; then
    need=$(( (BASH_REMATCH[1] + 10) * 1024 * 1024 * 1024 ))
    [ "$avail" -ge "$need" ] || die "Storage $PCT_STORAGE còn $((avail / 1024**3))G, cần ≥ $((need / 1024**3))G"
fi
echo "   Storage $PCT_STORAGE còn $((avail / 1024**3))G"

# ── 3. Build template ──────────────────────────────────────────────────────
step "3. Build template (~20–30 phút) — log: $LOG"
lxc-runner template 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
NEW=$(sed -n 's/^TEMPLATE_PCTID=\([0-9]*\)$/\1/p' "$LOG" | tail -1)
[ "$rc" -eq 0 ] && [ -n "$NEW" ] ||
    die "Build lỗi (exit $rc). Xem $LOG. LXC dở dang (nếu có) xóa bằng: pct destroy <id> --purge"
echo "   Template mới: $NEW"

# ── 4. Kiểm tra template mới ───────────────────────────────────────────────
step "4. Kiểm tra template $NEW"
sleep 15   # master.sh kết thúc bằng pct reboot
pct config "$NEW" | grep -E '^(hostname|cores|memory|swap|rootfs):' | sed 's/^/   /'
pct exec "$NEW" -- bash -c '
    set -e
    for i in $(seq 1 30); do systemctl is-active --quiet docker && break; sleep 2; done
    systemctl is-active --quiet docker
    docker run --rm hello-world > /dev/null
    if grep -q "\"iptables\" *: *false" /etc/docker/daemon.json; then echo "daemon.json còn iptables:false"; exit 1; fi
    docker run --rm curlimages/curl:8.10.1 -fsS -m 20 --retry 2 --retry-all-errors -o /dev/null \
        -w "docker bridge -> registry.npmjs.org %{http_code}\n" https://registry.npmjs.org
    docker rmi curlimages/curl:8.10.1 > /dev/null
    google-chrome --version; microsoft-edge --version; firefox --version
    node -v; npx playwright --version; aws --version
    ls /root/actions-runner/actions-runner-linux-x64-*.tar.gz
    ! test -f /root/actions-runner/.runner
' 2>&1 | sed 's/^/   /'
[ "${PIPESTATUS[0]}" -eq 0 ] || die "Template $NEW thiếu thành phần (xem output trên). Chưa đổi config."
echo "   ✅ Template $NEW đủ thành phần"

# ── 5. Trỏ config sang template mới ────────────────────────────────────────
step "5. Cập nhật SOURCE_CONTAINER_ID=$NEW"
cp -p "$CONFIG" "$CONFIG.bak.$(date +%Y%m%d-%H%M%S)"
sed -i "s/^SOURCE_CONTAINER_ID=.*/SOURCE_CONTAINER_ID=$NEW/" "$CONFIG"
grep '^SOURCE_CONTAINER_ID=' "$CONFIG" | sed 's/^/   /'

# ── 6. Test clone 1 runner ─────────────────────────────────────────────────
step "6. Test clone 1 runner từ template $NEW"
CLONE_LOG=$(mktemp)
lxc-runner clone 1 2>&1 | tee "$CLONE_LOG"
rc=${PIPESTATUS[0]}
TEST_ID=$(sed -n 's/^NEW_PCTID=\([0-9]*\)$/\1/p' "$CLONE_LOG" | tail -1)
rm -f "$CLONE_LOG"
[ "$rc" -eq 0 ] && [ -n "$TEST_ID" ] || die "Clone test lỗi (exit $rc)"

waited=0
until [ "$(lxc-runner status | awk -v id="$TEST_ID" '$1 == id {print $5}')" = "online" ]; do
    [ "$waited" -ge "$ONLINE_WAIT" ] && die "Runner $TEST_ID chưa online sau ${ONLINE_WAIT}s"
    sleep 10; waited=$((waited + 10))
done
echo "   ✅ Runner $TEST_ID online"

# ── 7. Bật lại timer ───────────────────────────────────────────────────────
step "7. Bật lại timer recycle"
systemctl start lxc-runner-recycle.timer
systemctl list-timers 'lxc-runner*' --no-pager | sed 's/^/   /'

echo
echo "✅ Xong. Template: $NEW · runner test: $TEST_ID · log build: $LOG"
lxc-runner status | head -1
if [ "$OLD_EXISTS" = "1" ] && [ "$OLD" != "$NEW" ]; then
    echo "⚠️ Template cũ $OLD vẫn còn — kiểm tra xong thì xóa: pct stop $OLD; pct destroy $OLD --purge"
fi
