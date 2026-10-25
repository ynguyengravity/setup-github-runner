# CONTEXT — GitHub Actions runner LXC trên Proxmox (nhánh `master`)

Nguồn context duy nhất cho nhánh `master`: hệ thống runner LXC và gói `lxc-runner-tools`.
Phần k3s + ARC nằm ở nhánh `v2` (`docs/proxmox-k3s-arc-guide.md`).

**Quy ước:** ✅ = đã kiểm chứng (ghi ngày + bằng chứng) · ⚠️ = chưa kiểm chứng / cần kiểm tra lại.
Không ghi điều chưa kiểm chứng như sự thật. Khi đổi code/config, cập nhật file này trong cùng commit.

Cập nhật lần cuối: 2026-10-25 ~11:40 (host 0.0.5 + GitHub App; đang build lại template 2 core / 8 GiB / 20G).

---

## 1. Tổng quan

- Mục tiêu: chạy self-hosted runner GitHub Actions cho org **`Gravity-Global`**, runner group **`VN-Team`**, dưới dạng LXC container trên một node Proxmox; tự dọn/rebuild runner khi đầy disk mà không cắt ngang job.
- Cách làm:
  1. `master.sh` tạo **container template** (Ubuntu 24.04 + browsers + Node + Playwright + Docker + AWS CLI + tarball runner).
  2. `clone.sh` clone template → đăng ký runner với GitHub.
  3. Gói `.deb` **`lxc-runner-tools`** bọc hai script trên thành lệnh `lxc-runner`, thêm `recycle` chạy bằng systemd timer.
- Repo: `github.com/ynguyengravity/setup-github-runner` — ✅ **public** (2026-10-23, `gh repo view`). **Không bao giờ commit token.**

## 2. Trạng thái hiện tại

| Hạng mục | Trạng thái |
|---|---|
| Gói trên host | ✅ `lxc-runner-tools 0.0.6` — `start_ct` xử lý lỗi `monitor socket` khi start lại template lúc 15:55:37 (journal timer 2026-10-25) |
| Timer + fill (2026-10-25) | ✅ timer chạy lại; lượt ~15:50 đang fill: clone **186** (`github-runner-186-20261025`, xong 15:55:43) → **187** (journal). ⚠️ tổng runner, `MAX_RUNNERS`/`MAX_CLONES_PER_RUN` trên host và tải CPU chưa xem |
| Auth GitHub trên host | ✅ **GitHub App** `gravityactionvn` (ID 1192728, Installation 63354448), key `/etc/lxc-runner/github-app.pem`: `require_token` → `mode=APP token=ghs_…` (2026-10-25 ~11:40). ⚠️ chưa ghi fingerprint key LXC; ⚠️ PAT cũ chưa thu hồi |
| Timer recycle | ✅ bật, chạy mỗi 15 phút (`systemctl list-timers` 2026-10-23 16:47: last 16:45, next 17:00) |
| **Số runner (mới nhất)** | ✅ **34** sau lượt timer 18:00 (journal `Xong: … added 2 … còn 34 runner`, 18:06:22): **đang chạy** 128, 132, 133, 134 (từ template 100) · **đang tắt** 30 runner `MAY` (101–127, 129–131) — user tự shutdown ~17:55 (`lxc-runner status`: `stopped`/`offline`; 102 GitHub vẫn báo `busy`) |
| Chuyển đổi runner cũ → mới | ⏳ đang chạy tự động: lượt 18:00 đã ghi 30 LXC tắt vào `stopped.list`. Từ lượt 18:15, mỗi lượt **xóa + clone thay 1** runner cũ (`MAX_REBUILDS_PER_RUN=1`) và **fill +2** (`MAX_CLONES_PER_RUN=2`) tới 50. Ước tính: tổng 50 lúc ~19:45, xóa hết runner cũ ~01:30–02:00 ngày 24/10. 102 bị bỏ qua tới khi GitHub hết `busy`. Tăng tốc: mục 9 |
| Số runner (trước đó) | ✅ 31 LXC, VMID 101–131, tất cả `running` + `online`, disk 13–38% (`lxc-runner status` 2026-10-23 ~16:40) → 32 sau test clone (xem dưới) |
| `MAX_RUNNERS` trên host | ✅ 50 (dòng `Runners: 31 / max 50`) |
| `DRY_RUN` trên host | ✅ `0` — timer **chạy thật** (dọn / rebuild / xóa LXC tắt) (`grep` config, 2026-10-23 ~17:50) |
| `FILL_TO_MAX` trên host | ✅ `1`, `MAX_CLONES_PER_RUN=2`, `MAX_RUNNERS=50` (`grep` config, 2026-10-23 ~17:55). ✅ chạy thật lúc 18:00: clone 133, 134, cả hai online, lượt mất ~5,7 phút (journal). ⚠️ chưa kiểm tra storage `local-lvm2` đủ cho tới 50 × 25G (sau khi chuyển sang 20G: 50 × 20G = 1000G) và tải CPU |
| `SOURCE_CONTAINER_ID` (template) | ✅ `100` (2026-10-23 ~17:35, `grep` config + `pct list`) |
| Cấu hình runner mới (2026-10-25) | Mặc định trong repo đổi thành **2 core / 8192 MiB / 20G** (swap giữ 4096). ⚠️ **chưa áp dụng trên host**: `/etc/lxc-runner/lxc-runner.env` là conffile (nâng cấp gói không ghi đè) và template 100 vẫn 25G → các bước ở mục 9 |
| Template 100 (2026-10-25) | ✅ build lại: `github-runner-100-20261025`, **2 core / 8192 MiB / 20G** `local-lvm2` (`pct config 100`). ✅ Docker `active` + `hello-world`; Chrome 156.0.8078.47, Edge 156.0.4314.42, Firefox 158.0.1, Node v24.22.1, Playwright 1.64.1, AWS CLI 2.38.5; tarball 2.338.0; chưa có `.runner` (`pct exec 100`, ~12:20). Template cũ (3 core/16 GiB/25G) đã xóa trước khi build. `SOURCE_CONTAINER_ID=100` không đổi. ✅ clone từ template mới chạy (runner 186, 187 do fill tạo) |
| Lỗi `pct start`/`pct reboot` (2026-10-25) | ✅ 2 lần build gặp `failed to connect to monitor socket` (lần 1 ở `pct start`, lần 2 ở `pct reboot` cuối). Lần 2 container **vẫn chạy** (`CT 100 already running`) → `pct` báo lỗi dù container lên (nghi host bận, start chậm). `/dev/net/tun` và config bình thường. Sửa: hàm `start_ct` (retry ×3, kiểm tra `pct status` sau lỗi) trong `master.sh`/`clone.sh`, reboot lỗi thì start lại; start lại template cuối `clone.sh` lỗi chỉ cảnh báo — ✅ release `v0.0.6`, đã hoạt động trên host (lần 3: `pct start 100` báo lỗi nhưng container chạy, clone 186 vẫn hoàn tất). Khuyên để template **tắt hẳn** (`pct stop 100; pct set 100 --onboot 0`) để `clone.sh` không phải start lại nó sau mỗi clone |
| Template 100 (2026-10-23, đã xóa) | ✅ build lại bằng 0.0.4, `github-runner-100-20261023`, 3 core / 16384 MiB / 25G `local-lvm2` (`pct config 100`). ✅ Docker `active` + `hello-world` chạy; Chrome 156.0.8078.47, Edge 156.0.4314.42, Firefox 158.0.1, Node v24.22.1, Playwright 1.64.1, AWS CLI 2.38.5; tarball runner 2.338.0; chưa có `.runner` (kiểm tra bằng `pct exec 100`, 2026-10-23 ~17:40). Lần build trước bằng 0.0.3 lỗi ở bước Docker (✅ `Unit docker.service not found`); nguyên nhân nghi do `DRY_RUN` lọt vào container (mục 8) — ⚠️ chưa chạy lệnh xác nhận |
| Clone từ template 100 | ✅ 2026-10-23 17:34–17:40 (output lệnh): `recycle` ép ngưỡng trên LXC 128 → drain, dọn, clone **132** (`github-runner-132-20261023`), chờ online OK, xóa 128 — ~3 phút, copy ~6,1 GB/clone. Sau đó `lxc-runner clone 1` tạo lại **128** (`github-runner-128-20261023`, VMID dùng lại) |
| Runner sau test | ✅ 32 (theo output): 30 runner `MAY` (101–127, 129–131) + 2 runner từ template 100 (128, 132). ✅ `github-runner-128-20261023` và `github-runner-132-20261023` **Idle** trên GitHub, group `VN-Team`, labels `self-hosted, X64, Linux, vn-gaqc-docker, test-setup` (ảnh chụp trang Runners của org, 2026-10-23 ~17:45). ⚠️ chưa xác nhận runner cũ `github-runner-128-20261023MAY` đã biến mất khỏi danh sách |
| Nguồn gốc 30 runner `MAY` | ⚠️ tên dạng `github-runner-1xx-20261023MAY` — hậu tố `MAY` **không** do script trong repo tạo; cấu hình chưa kiểm tra. Đang bị thay dần (dòng "Chuyển đổi") |
| OS host | ✅ Debian 13 (libc `2.41-12+deb13u4` trong output apt, 2026-10-23) |
| OS trong container | ✅ Ubuntu 24.04 (libc `2.39-0ubuntu8.9` trong output build template) |
| ARC (nhánh `v2`) | ⚠️ theo ghi chú 2026-10-23 sáng: k3s + ARC đang chạy, scale set `vn-gaqc-docker`, maxRunners 40. Chưa kiểm tra lại song song với 31 LXC |

## 3. Proxmox host

⚠️ Các số dưới đây lấy từ discovery 2026-10-22 (nhánh `v2`, `scripts/pve-discovery.sh`), chưa đo lại trên `master`:

- Node `GG-Nha-VM-GA`, Xeon Silver 4109T **32 thread**, 376 GiB RAM. CPU đã 76–89% bận trước khi thêm runner; RAM cấp phát ~3,6× thực.
- Mạng: `vmbr0` LAN 10.128.6.102/24; **`vmbr1`** NAT 192.168.8.1/22, DHCP 192.168.8.10–192.168.11.254 (runner LXC lấy IP DHCP ở đây). MTU đường ra ~1480.
- Storage: **`local-lvm2`** (LVM thick, ~348 GB trống lúc đo) — mỗi LXC chiếm trọn `PCTSIZE`. `local-lvm` (thin) gần đầy, không dùng.
- Truy cập: chỉ qua **shell của Proxmox web UI** (không SSH từ Mac). Lệnh dài chạy trong `tmux`.

Kiểm tra lại: `nproc; free -g; uptime; pvesh get /storage/local-lvm2/status --output-format json | jq '.avail/1024/1024/1024|floor'`.

## 4. Repo

```
lxc_create_github_actions_runner.master.sh   tạo template (đọc config từ env)
lxc_create_github_actions_runner.clone.sh    clone template + đăng ký runner (in NEW_PCTID=<id>)
package/
  lxc-runner                 CLI → /usr/sbin/lxc-runner
  lib/common.sh              log, load_config, GitHub API, pvesh, lock
  lib/recycle.sh             logic recycle
  lxc-runner.env             config mẫu → /etc/lxc-runner/lxc-runner.env (conffile, 600)
  systemd/lxc-runner-recycle.{service,timer}
  debian/{control,conffiles,postinst,prerm,postrm}
  build-deb.sh               build dist/lxc-runner-tools_<ver>_all.deb
  README.md                  hướng dẫn cài ngắn
.github/workflows/release-deb.yml   tag v* → lint + build + đính .deb vào Release
.github/workflows/test-runner.yml   (cũ) chạy trên label test-setup mỗi push master — xem mục 9
```

Nhánh: `master` = LXC (file này) · `v2` = k3s + ARC. Commit `7d59d3b v-optimize` đã xóa bộ công cụ cũ (Python `lxc_runner/`, `container_scripts/`, `install.sh`, monitor systemd…) — có thể xem lại bằng `git show 7d59d3b~1:<path>`.

## 5. Template & runner

`master.sh` (`lxc-runner template`) tạo LXC từ `ubuntu-24.04-standard_24.04-2`:

| Thông số | Giá trị mặc định (config) |
|---|---|
| CPU / RAM / swap | `PCT_CORES=2`, `PCT_MEMORY=8192` MiB, `PCT_SWAP=4096` MiB (2026-10-23 → 10-25: 3 / 16384 / 4096; trước 2026-10-23: 5 / 32768 / 32768) |
| Disk | `PCTSIZE=20G` trên `PCT_STORAGE=local-lvm2` (2026-10-23 → 10-25: 25G; trước: 50G) |
| Mạng | `PCT_BRIDGE=vmbr1`, DHCP, firewall=1 |
| Chế độ | **privileged** (`-unprivileged 0`), `nesting=1,keyctl=1`, `lxc.cgroup2.devices.allow: a`, `lxc.cap.drop:` rỗng, TUN `/dev/net/tun` (cho Docker + OpenVPN) |
| Root | mật khẩu **khóa** (`passwd -l root`); vào shell bằng `pct enter <id>` |
| Cài sẵn | Chrome, Edge, Firefox (PPA), xvfb, Node 24 (NodeSource), Playwright + browsers, OpenVPN, Docker (`get.docker.com`, `daemon.json` `iptables:false`), AppArmor tắt, AWS CLI v2, `apt upgrade`, tarball runner `v2.338.0` ở `/root/actions-runner/` |
| Cuối | `pct reboot`, in `TEMPLATE_PCTID=<id>` |

`clone.sh` (`lxc-runner clone N`): dừng template (nếu đang chạy) → `pct clone --full` → hostname `github-runner-<id>-<YYYYMMDD>` → áp `PCT_CORES/MEMORY/SWAP` nếu đặt → start → chờ DNS `api.github.com` (≤60s) → reset machine-id, khóa root → lấy registration token → `config.sh --unattended --replace` (labels `RUNNER_LABELS`, group `RUNNER_GROUP`) → service + `onboot=1` → start lại template nếu lúc đầu đang chạy → in `NEW_PCTID=<id>`.

- **Disk của clone = disk của template** (`pct clone --full` copy nguyên rootfs; `clone.sh` không resize). `PCTSIZE` chỉ có tác dụng khi build template. LVM không thu nhỏ được rootfs → muốn runner nhỏ hơn phải build lại template. CPU/RAM/swap thì `clone.sh` áp lại theo config ở mỗi clone.
- **Tên runner trên GitHub = hostname LXC.** Recycle dựa vào điều này để map LXC ↔ runner.
- `--replace`: VMID vừa xóa có thể được dùng lại ngay → cùng tên trong ngày; `--replace` thay bản đăng ký cũ thay vì lỗi.
- Labels mặc định `vn-gaqc-docker,test-setup` — ⚠️ trùng tên scale set ARC (mục 9).

## 6. Gói `lxc-runner-tools`

### Lệnh

| Lệnh | Việc |
|---|---|
| `lxc-runner template` | chạy `master.sh` (cache template ở `/var/lib/lxc-runner/cache`) |
| `lxc-runner clone [N]` | chạy `clone.sh` N lần |
| `lxc-runner recycle [--dry-run]` | dọn/rebuild/xóa/bù runner (mục 7) |
| `lxc-runner status` | `Runners: N / max M` + bảng VMID, disk %, GitHub online/offline, busy |
| `lxc-runner version` | phiên bản |

`template`/`clone`/`recycle` dùng **chung lock** `/var/lib/lxc-runner/lxc-runner.lock`: `template`/`clone` chờ; `recycle` gặp lock thì log `Đang có recycle/clone/template khác chạy — bỏ qua lượt này` và thoát (✅ thấy lúc 16:45 khi đang build template).

### Config `/etc/lxc-runner/lxc-runner.env`

Định dạng `KEY=VALUE`, đọc nguyên văn (không `eval`). **Biến môi trường khi chạy lệnh ghi đè file** (vd `PCT_CORES=6 lxc-runner clone`). Mỗi lần chạy đọc lại file → sửa xong **không cần restart** gì.

| Nhóm | Key (mặc định) |
|---|---|
| GitHub auth | **App** (khuyên dùng, từ bản kế tiếp sau 0.0.4): `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PRIVATE_KEY_FILE=/etc/lxc-runner/github-app.pem` — đặt `GITHUB_APP_ID` thì dùng App. **PAT** (dự phòng): `GITHUB_TOKEN` (classic, `admin:org`) |
| GitHub | `ORGNAME=Gravity-Global`, `RUNNER_GROUP=VN-Team`, `RUNNER_LABELS=vn-gaqc-docker,test-setup`, `GITHUB_RUNNER_URL` (v2.338.0) |
| Template | `SOURCE_CONTAINER_ID=100`, `TEMPL_URL`, `PCTSIZE=20G`, `PCT_CORES=2`, `PCT_MEMORY=8192`, `PCT_SWAP=4096`, `PCT_STORAGE=local-lvm2`, `PCT_BRIDGE=vmbr1` |
| Recycle | `DRY_RUN=1`, `DISK_THRESHOLD=90`, `CLEANUP=1`, `CLEAN_TARGET=80`, `MAX_REBUILDS_PER_RUN=1`, `MAX_RUNNERS=` (rỗng = không giới hạn), `FILL_TO_MAX=0`, `MAX_CLONES_PER_RUN=2`, `SKIP_TAG=lxc-runner-skip`, `REBUILD_HOURS=` (vd `1-6`), `LXC_IDS=` (vd `101,102`), `LXC_NAME_PATTERN=^github-runner-`, `STORAGE_MARGIN_GB=10` |
| Thông báo | `SLACK_WEBHOOK_URL`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` (rỗng = chỉ log) |

### Timer

`OnCalendar=*:0/15` (phút :00 :15 :30 :45, trễ ≤1 phút), `OnBootSec=10min`, `Persistent=true`. Không chạy chồng. Đổi lịch: `systemctl edit lxc-runner-recycle.timer` → `[Timer]` / `OnCalendar=` / `OnCalendar=*:0/30`.

## 7. Recycle — thuật toán

Chỉ xét LXC tên khớp `LXC_NAME_PATTERN`, **trừ** template `SOURCE_CONTAINER_ID` và LXC gắn tag `SKIP_TAG`. **Tổng** = số LXC đó (kể cả đang tắt). Không đọc được GitHub API → dừng cả lượt.

**LXC đang chạy, disk ≥ `DISK_THRESHOLD`:**
1. Không có `/root/actions-runner/.runner` → bỏ qua (template, LXC hỏng).
2. Bận (GitHub `busy` hoặc có tiến trình `Runner.Worker`) → bỏ qua, lượt sau thử lại.
3. `DRY_RUN=1` → chỉ log.
4. **Drain**: gỡ custom labels trên GitHub → chờ `DRAIN_WAIT` (20s) → kiểm tra bận lại (bận thì trả labels, bỏ qua) → stop runner service.
5. **Tổng > `MAX_RUNNERS`** → gỡ đăng ký + xóa LXC, **không dọn, không clone**.
6. **Tổng ≤ `MAX_RUNNERS`** → dọn (`docker system prune -af`, `docker volume prune`, `_work/*` trừ `_tool`/`_actions`, `apt-get clean`, journal 100M, cache npm, `/tmp` >1 ngày). Disk < `CLEAN_TARGET` → start runner, trả labels, xong.
7. Vẫn đầy → rebuild (tối đa `MAX_REBUILDS_PER_RUN`/lượt, trong `REBUILD_HOURS` nếu đặt):
   - storage đủ (template maxdisk + `STORAGE_MARGIN_GB`): clone mới → chờ online (`ONLINE_WAIT` 180s) → gỡ đăng ký + xóa cũ; lỗi thì giữ cũ.
   - không đủ: gỡ đăng ký + xóa cũ → clone mới.

**LXC đang tắt** — chỉ xử lý khi đủ cả: tắt **2 lượt liên tiếp** (lưu ở `/var/lib/lxc-runner/stopped.list`, theo `vmid:tên`), **không bị lock** Proxmox, **có runner cùng tên trên GitHub** (chặn xóa nhầm template cũ). Khi đó gỡ đăng ký + xóa; tổng ≤ max thì clone thay.

**Bù số lượng** — `FILL_TO_MAX=1` và tổng < `MAX_RUNNERS`: cuối lượt clone thêm ≤ `MAX_CLONES_PER_RUN` (kiểm tra storage trước mỗi clone). Bỏ qua khi đặt `LXC_IDS`.

**Giới hạn mỗi lượt** (theo loại hành động, không phải "1 việc mỗi lượt"):

| Hành động | Giới hạn | Mặc định |
|---|---|---|
| Fill (tạo mới cho đủ max) | `MAX_CLONES_PER_RUN` | 2 |
| Rebuild / thay thế (đầy disk, hoặc LXC tắt khi tổng ≤ max) | `MAX_REBUILDS_PER_RUN` | 1 |
| Xóa không thay (tổng > max) | không giới hạn | — |
| Dọn disk | không giới hạn | — |

Mỗi clone ~3 phút (copy ~6,1 GB). Lượt dài hơn 15 phút thì các lượt trùng giờ tự bỏ qua (lock). `lxc-runner clone N` chạy tay không bị giới hạn mỗi lượt.

**Xóa LXC** = `DELETE /orgs/Gravity-Global/actions/runners/{id}` + `pct stop` + `pct destroy --purge` (xóa config, rootfs trên `local-lvm2`, khỏi backup/replication/HA).

**Không bao giờ:** tự bật LXC đang tắt; xóa runner thừa khi disk chưa đầy; đụng template / LXC có tag skip / VM khác.

Chạy thử một vòng đầy đủ trên 1 runner rảnh:
`DRY_RUN=0 DISK_THRESHOLD=1 CLEAN_TARGET=1 LXC_IDS=<id> lxc-runner recycle`

## 8. Bảo mật

**Auth GitHub bằng App** (từ 0.0.5; ✅ đang dùng trên host từ 2026-10-25):
- Host ký JWT RS256 bằng `openssl` (sống 10 phút) → `POST /app/installations/{id}/access_tokens` → installation token (1 giờ, cache tới phút 50) → dùng thay PAT cho mọi API runner và truyền cho `clone.sh` làm `GITHUB_TOKEN`. Đã test bằng key giả: JWT verify OK, 1 lần đổi token/lượt, PAT fallback chạy.
- App dùng lại theo nhánh `v2` (`docs/github-app.md`): `gravityactionvn`, ID `1192728`, Installation `63354448`, đã có `Self-hosted runners` = Read and write (✅ theo doc v2, 2026-10-22). Tạo **private key riêng cho LXC** (thêm key không vô hiệu key của ARC), ghi fingerprint vào doc v2 mục Lịch sử.
- Cần đồng hồ host đúng (JWT): `timedatectl`, `chronyc tracking`.
- ⚠️ **Rủi ro**: `gravityactionvn` có quyền rộng (code, workflows, secrets… trên mọi repo). Runner LXC là **privileged** (`cgroup2.devices.allow: a`, không drop cap) → job có thể thoát ra host và đọc key trong `/etc/lxc-runner`. PAT `admin:org` hiện tại cũng có rủi ro tương tự. Khuyên: **App riêng chỉ có `Self-hosted runners`** (thông số ở `docs/github-app.md` nhánh `v2`).

- `pct exec` (lxc-attach) **giữ environment của host** → biến host lọt vào lệnh chạy trong container. Từ **0.0.4**: `master.sh`, `clone.sh`, `recycle.sh` dùng `export -n` cho `GITHUB_TOKEN`, `DRY_RUN`, webhook; recycle truyền token tường minh cho `clone.sh`.
- Sự cố đã biết: build template bằng 0.0.3 → `DRY_RUN=1` lọt vào `get.docker.com` (script này coi `DRY_RUN` khác rỗng là chạy thử) → Docker không được cài; PAT cũng nằm trong env của các script cài đặt trong template đó. ⚠️ Cân nhắc **xoay PAT** (tạo mới → sửa config → thu hồi cũ).
- Config 600, conffile (nâng cấp không ghi đè). `apt remove` **giữ** token; `apt purge` mới xóa.
- Container privileged + AppArmor tắt (cần cho Docker/TUN trong LXC) — chấp nhận, chưa chuyển unprivileged.

## 9. Việc còn mở / rủi ro

- ⏳ **Áp dụng cấu hình 2 core / 8 GiB / 20G lên host** (quyết định 2026-10-25, chưa làm):
  1. Sửa `/etc/lxc-runner/lxc-runner.env`: `PCTSIZE=20G`, `PCT_CORES=2`, `PCT_MEMORY=8192` (từ đây mọi clone mới nhận CPU/RAM mới, nhưng disk vẫn 25G theo template).
  2. Runner đang có — CPU/RAM đổi được ngay, không cần tắt: `for id in $(pct list | awk '$NF ~ /^github-runner-/ && $1!=100 {print $1}'); do pct set $id --cores 2 --memory 8192; done`. Job đang chạy có thể bị OOM nếu đang dùng >8 GiB.
  3. Disk 20G: `tmux new -s tpl; lxc-runner template` → ghi ID in ra (`TEMPLATE_PCTID=<id>`) vào `SOURCE_CONTAINER_ID` → kiểm tra `pct config <id>` có `size=20G` → xóa template 100 cũ khi chắc chắn. Runner 25G cũ chỉ được thay khi recycle rebuild (đầy disk / tắt) hoặc xóa tay + `lxc-runner clone N`.
  4. Ghi lại kết quả (✅ + bằng chứng) vào mục 2.
  - ⚠️ Chưa đo: 8 GiB có đủ cho job browser/Playwright + Docker không; 20G với `DISK_THRESHOLD=90` → dọn khi ≥18G dùng, template đã chiếm ~6,1 GB.

- ⏳ **Chuyển đổi 30 runner `MAY` (đang tắt)** — timer tự làm, chậm (~1/lượt). Tăng tốc, chọn một:
  - sửa env `MAX_REBUILDS_PER_RUN=5` (xóa + thay 5/lượt), xong đặt lại `1`;
  - hoặc xóa hết ngay, không thay (khi `systemctl is-active lxc-runner-recycle.service` = `inactive`):
    ```bash
    IDS=$(pct list | awk '$2=="stopped" && $NF ~ /MAY$/ {print $1}' | paste -sd, -)
    DRY_RUN=0 MAX_RUNNERS=0 LXC_IDS="$IDS" lxc-runner recycle
    ```
    rồi fill bù (+2/lượt) hoặc `lxc-runner clone N`.
  - 102 (`busy` trên GitHub dù đã tắt — job bị cắt khi shutdown): chờ GitHub hết busy, hoặc `pct destroy 102 --purge` + xóa runner trên trang Runners.
- Log: `[237B blob data]` trong journal là progress bar của `curl` trong `clone.sh` (có thể thêm `-s`). `memory peak ~12G` của service là page cache do rsync khi clone, không phải RAM bị giữ.
- ⚠️ **Trùng label với ARC**: `RUNNER_LABELS` chứa `vn-gaqc-docker` = tên scale set ARC → job chia giữa LXC và ARC nếu ARC còn chạy. (Đã quyết định để nguyên — 2026-10-23.)
- ⚠️ **Tải CPU**: 31 LXC + ARC trên 32 thread. `MAX_RUNNERS=50` + `FILL_TO_MAX=1` sẽ clone thêm 19. Đo `uptime` trước khi tăng.
- ⚠️ **Docker `iptables:false`** trong container: Docker network có thể không có NAT ra ngoài. Chưa test (đã quyết định bỏ qua — 2026-10-23).
- **Workflow `test-runner.yml`**: ✅ nhiều lượt `queued` mãi (2026-10-23, `gh run list`); mỗi push master thêm 1 lượt. Nguyên nhân: repo này là repo **cá nhân** (`ynguyengravity/…`), runner của org `Gravity-Global` không phục vụ repo ngoài org → `runs-on: test-setup` không bao giờ có runner. Workflow còn giả định user `test` (runner chạy root). Cần hủy run + bỏ trigger `push` (hoặc xóa workflow).
- **Release có file zip thừa**: ✅ `v0.0.2`–`v0.0.4` có `lxc-runner-tools.zip` (bên trong là bản `0.0.0+master`) cạnh file `.deb` đúng. **Chỉ cài `.deb`.**

## 10. Quy trình release & cài

1. Sửa code → commit → push `master`.
2. `git tag vX.Y.Z && git push origin vX.Y.Z` → workflow `release-deb.yml` (ubuntu-latest, GitHub-hosted) chạy `bash -n` + `shellcheck -S error` + build → đính `lxc-runner-tools_X.Y.Z_all.deb` vào Release. Không cần upload tay.
3. Trên Proxmox:
   ```bash
   cd /tmp
   curl -fLO https://github.com/ynguyengravity/setup-github-runner/releases/download/vX.Y.Z/lxc-runner-tools_X.Y.Z_all.deb
   systemctl is-active lxc-runner-recycle.service   # chờ "inactive"
   apt install ./lxc-runner-tools_X.Y.Z_all.deb      # dpkg hỏi lxc-runner.env → N (giữ bản của mình)
   lxc-runner version
   ```

Vòng đời gói:

| Lệnh | Kết quả |
|---|---|
| cài | file vào `/usr/sbin`, `/usr/lib/lxc-runner`, `/lib/systemd/system`, `/etc/lxc-runner`; `postinst` chmod 600, `daemon-reload`; **timer không tự bật** |
| nâng cấp | thay script/unit; timer giữ trạng thái; config giữ (hỏi nếu file mẫu đổi) |
| `apt remove` | `prerm` tắt timer + dừng service; giữ config + `/var/lib/lxc-runner` |
| `apt purge` | xóa thêm `/etc/lxc-runner`, `/var/lib/lxc-runner` |
| — | gói **không** đụng LXC/runner/template khi gỡ |

Cài lại đúng cùng phiên bản cần `apt install --reinstall`.

## 11. Vận hành nhanh

```bash
lxc-runner status
lxc-runner recycle --dry-run
journalctl -u lxc-runner-recycle --since today --no-pager | grep -E "Recycle:|Runners:|WARN|Fill|Xong"
systemctl list-timers 'lxc-runner*' --no-pager
pct set <id> --tags lxc-runner-skip          # cấm script đụng vào LXC này
tmux new -s tpl; lxc-runner template          # build template
```

## 12. Nhật ký quyết định (2026-10-23)

- Review script cũ: sửa phiên bản runner lệch (clone 2.334 ↔ master 2.338), hậu tố `-27` gắn cứng, template luôn bị bật lại sau clone, `passwd -d root`, token hiện khi gõ / in ra log, tài nguyên quá lớn, `sleep` cố định thay vì chờ mạng.
- Bỏ qua có chủ đích: label `test-setup` trên runner production; trùng label ARC; Docker `iptables:false`.
- Tài nguyên template: giảm một nửa so với gốc → 3 core / 16 GiB / 25G, swap 4 GiB.
- Đóng gói `.deb` (bash) thay vì binary Go / tar.gz.
- Recycle: dọn trước rồi mới rebuild; không giới hạn khung giờ mặc định; thông báo tắt mặc định; `DRY_RUN=1` mặc định.
- Số lượng: `> max` + đầy → xóa không clone; `≤ max` + đầy → dọn/xóa + clone; `FILL_TO_MAX` (tùy chọn) để bù.
- LXC đang tắt → xóa + clone thay (với 4 điều kiện an toàn ở mục 7).
- `--replace` khi đăng ký để xử lý VMID dùng lại.
- 0.0.4: chặn env host lọt vào container.
- 2026-10-25: giảm tài nguyên runner mặc định → 2 core / 8 GiB / 20G (swap giữ 4 GiB).
