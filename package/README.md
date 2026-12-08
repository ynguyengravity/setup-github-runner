# lxc-runner-tools

Gói `.deb` cho Proxmox: tạo template, clone runner GitHub Actions (LXC), và tự dọn/rebuild runner khi disk đầy **lúc runner đang rảnh**.

## Cài đặt (trên Proxmox shell)

```bash
VER=1.0.0
curl -fLO https://github.com/ynguyengravity/setup-github-runner/releases/download/v${VER}/lxc-runner-tools_${VER}_all.deb
apt install ./lxc-runner-tools_${VER}_all.deb

nano /etc/lxc-runner/github-app.pem      # private key GitHub App (dán cả dòng BEGIN/END)
chmod 600 /etc/lxc-runner/github-app.pem
nano /etc/lxc-runner/lxc-runner.env      # GITHUB_APP_ID, GITHUB_APP_INSTALLATION_ID (hoặc GITHUB_TOKEN), SOURCE_CONTAINER_ID...
lxc-runner status
lxc-runner recycle --dry-run
```

Bật tự động (mỗi 15 phút) sau khi log dry-run ổn:

```bash
systemctl enable --now lxc-runner-recycle.timer
journalctl -u lxc-runner-recycle -f
```

Khi đã tin tưởng, đổi `DRY_RUN=0` trong config.

Nâng cấp: cài `.deb` mới (config giữ nguyên). Gỡ: `apt remove lxc-runner-tools` (`apt purge` xóa cả config).

## Lệnh

| Lệnh | Việc làm |
|---|---|
| `lxc-runner template` | Tạo container template (= `lxc_create_github_actions_runner.master.sh`) |
| `lxc-runner clone [N]` | Clone N runner từ template (= `lxc_create_github_actions_runner.clone.sh`) |
| `lxc-runner recycle [--dry-run] [--force-update]` | Dọn/rebuild runner có disk >= `DISK_THRESHOLD`; `--force-update`: thay cả LXC khác template/cấu hình hiện tại |
| `lxc-runner status` | VMID, disk %, trạng thái GitHub, bận/rảnh (LXC nhiều runner: `k/n`) |

Biến môi trường ghi đè config: `PCT_CORES=6 lxc-runner clone 2`.

`RUNNERS_PER_CT=N` (>1): mỗi LXC chạy N runner (`/root/actions-runner-<i>`, tên `<hostname>-<i>`), dùng chung CPU/RAM/disk/Docker/port. `MAX_RUNNERS` đếm **LXC**. Không đặt = 1 runner/LXC như cũ. Config mẫu: `RUNNERS_PER_CT=2`.

Labels: mọi runner mang `RUNNER_LABELS` (mẫu: `vn-gaqc-docker`); riêng runner số 1 của mỗi LXC mang thêm `VPN_RUNNER_LABEL` (mặc định `vn-vpnqc-docker`) → mỗi LXC có đúng 1 runner nhận job `vn-vpnqc-docker` (`RUNNERS_PER_CT=1` thì runner duy nhất mang cả hai). Đặt `VPN_RUNNER_LABEL` trong `RUNNER_LABELS` bị từ chối (`clone.sh` exit 1, `recycle` exit 2). Chỉ áp cho LXC clone mới; LXC cũ giữ labels cũ cho tới khi bị thay.

## Recycle hoạt động thế nào

Với mỗi container khớp `LXC_NAME_PATTERN` (trừ template `SOURCE_CONTAINER_ID`):

1. Disk < `DISK_THRESHOLD` → bỏ qua.
2. Runner bận (GitHub API `busy` hoặc có tiến trình `Runner.Worker`) → bỏ qua, lượt sau thử lại.
3. Drain: gỡ custom labels trên GitHub → chờ `DRAIN_WAIT` → kiểm tra lại → stop runner service.
   - Tổng số runner > `MAX_RUNNERS` → gỡ đăng ký + xóa LXC, **không clone thêm** (bỏ qua bước 4–5).
4. Dọn: `docker system prune -af`, `_work` (giữ `_tool`, `_actions`), apt cache, journal. Disk < `CLEAN_TARGET` → start lại runner, trả labels.
5. Vẫn đầy → rebuild (tối đa `MAX_REBUILDS_PER_RUN` mỗi lượt, trong `REBUILD_HOURS` nếu có):
   - Storage đủ chỗ: clone mới → chờ online → gỡ đăng ký + xóa cũ. Lỗi thì giữ container cũ.
   - Không đủ: gỡ đăng ký + xóa cũ → clone mới.

`FORCE_UPDATE=1` (hoặc `--force-update`): LXC khác template hiện tại (ghi trong `/etc/lxc-runner-ct.env` khi clone; LXC cũ không có → lỗi thời), khác `RUNNERS_PER_CT`, `PCT_CORES`, `PCT_MEMORY` lúc clone → drain → rebuild (tổng > `MAX_RUNNERS`: xóa), tối đa `MAX_REBUILDS_PER_RUN` mỗi lượt. Bật sau khi đã build template mới.

LXC thiếu runner (vd 4/5 online trên GitHub so với số runner cấu hình trong LXC): lượt đầu start lại runner service, lượt sau vẫn thiếu thì thay cả LXC (`/var/lib/lxc-runner/degraded.list`). Runner clone mới có `Restart=always` nên process chết tự lên lại sau 30s.

LXC cần xử lý mà đang bận: gỡ labels, giữ trạng thái drain qua các lượt (`/var/lib/lxc-runner/draining.list`, tối đa `MAX_DRAINING` LXC) tới khi hết job.

Container **đang tắt**: chỉ xử lý khi tắt 2 lượt timer liên tiếp, không bị Proxmox lock, và có runner cùng tên trên GitHub (để không xóa nhầm template cũ). Khi đó gỡ đăng ký + xóa; tổng ≤ `MAX_RUNNERS` thì clone thay.

`NIGHTLY_REBUILD=1`: trong `NIGHTLY_HOURS` (mặc định `21-6`), LXC disk > `NIGHTLY_DISK_THRESHOLD` % (mặc định 50) và clone đã ≥ `NIGHTLY_MIN_AGE_HOURS` giờ (mặc định 12) → thay bằng LXC mới (bận thì gỡ labels chờ job xong, không dọn trước), tính chung `MAX_REBUILDS_PER_RUN`. LXC có disk cao được xét trước.

`FILL_TO_MAX=1`: cuối mỗi lượt, tổng < `MAX_RUNNERS` thì clone thêm (tối đa `MAX_CLONES_PER_RUN`).

Quá `RUN_TIME_BUDGET_MIN` phút (mặc định 40) kể từ đầu lượt thì không bắt đầu rebuild/clone mới, để lượt sau — tránh lượt vượt `TimeoutStartSec` (2 giờ) và bị systemd giết giữa chừng.

Bỏ qua hẳn một container (vd. cố ý tắt): `pct set <id> --tags lxc-runner-skip`.

Clone dùng `config.sh --replace`: VMID vừa xóa có thể được dùng lại ngay, ra cùng tên runner trong ngày — `--replace` thay bản đăng ký cũ thay vì lỗi.

An toàn: lock chung giữa `recycle`/`clone`/`template` (recycle không bao giờ thấy container clone dở); không đọc được GitHub API thì dừng; bỏ qua container không có `/root/actions-runner*/.runner`.

## Build

Tag `v*` → workflow `.github/workflows/release-deb.yml` build và đính `.deb` vào GitHub Release.
Build tay trên máy Debian/Ubuntu: `package/build-deb.sh 1.0.0` → `dist/`.
