# CONTEXT — GitHub Actions runner LXC trên Proxmox (nhánh `master`)

Nguồn context duy nhất cho nhánh `master`: hệ thống runner LXC và gói `lxc-runner-tools`.
Phần k3s + ARC nằm ở nhánh `v2` (`docs/proxmox-k3s-arc-guide.md`).

**Quy ước:** ✅ = đã kiểm chứng (ghi ngày + bằng chứng) · ⚠️ = chưa kiểm chứng / cần kiểm tra lại.
Không ghi điều chưa kiểm chứng như sự thật. Khi đổi code/config, cập nhật file này trong cùng commit.

Cập nhật lần cuối: 2026-12-08 (2 runner/LXC + label `vn-vpnqc-docker` trên runner 1 — mục 5, 9, 12; release `v0.0.6.1x5.5`, **chưa cài lên host**). Trước đó 2026-11-06: Docker trong LXC bật lại iptables/NAT — mục 9; release `v0.0.6.1x5.4`, **chưa test trên LXC thật, chưa cài lên host**.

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
| **Cấu hình mới (2026-10-28)** | Branch **`1x5`** (chưa merge `master`), release **`v0.0.6.1x5`**: mỗi LXC **6 core / 16384 MiB / 30G**, **`RUNNERS_PER_CT=5`** runner/LXC, **`MAX_RUNNERS=30`** LXC → 150 runner GitHub. Thêm `FORCE_UPDATE` để thay dần LXC cũ, tự xử lý LXC thiếu runner (mục 7). ✅ Kiểm tra: `bash -n`, `shellcheck -S warning` sạch; chạy `recycle`/`status`/`clone.sh` với `pct`/`pvesh`/GitHub API **giả lập** (force update, drain qua nhiều lượt, 1/5 runner offline qua 3 lượt, `pct exec` lỗi, config cũ thiếu key mới, dry-run). ✅ Release `v0.0.6.1x5` (tag → `02492cd` trên `1x5`, workflow 2026-10-28 09:13): giải nén `lxc-runner-tools_0.0.6.1x5_all.deb` thấy code mới (`FORCE_UPDATE`, `degraded.list`, `Restart=always`) + config mẫu 6/16/30G × 5. Tag này lúc đầu trỏ nhầm `master` cũ (`28b2a40`) → đã dời tag, xóa file zip bản `1x5`. Đã cài lên host (dòng dưới); chưa build template / clone LXC mới. ⚠️ **Tài nguyên host không đủ** (mục 9). Các bước áp dụng: mục 9 |
| Gói trên host | ✅ **`0.0.6.1x5`** (2026-10-28 ~16:20, `apt install --force-confnew`, `lxc-runner version`). Timer **đang tắt** (`inactive`) — bật lại ở cuối `rebuild-template.sh`. Backup config cũ: `/root/lxc-runner.env.bak.20261028` |
| Config trên host (2026-10-28 ~16:22, `grep`) | ✅ = file mẫu: App 1192728/63354448 + key `github-app.pem` (600), `SOURCE_CONTAINER_ID=100`, `PCT_CORES=6`, `PCT_MEMORY=16384`, `RUNNERS_PER_CT=5`, `DRY_RUN=0`, `MAX_REBUILDS_PER_RUN=3`, `MAX_RUNNERS=30`, `FILL_TO_MAX=1`, `MAX_CLONES_PER_RUN=5`, `FORCE_UPDATE=0`. Config cũ trước đó (`diff`): `PCTSIZE=25G`, `PCT_CORES=3`, `MAX_RUNNERS=70`, `MAX_REBUILDS_PER_RUN=10`, `MAX_CLONES_PER_RUN=10` |
| ❗ Template | ✅ **VMID 100 không tồn tại** (`pct config 100` → `Configuration file 'nodes/GG-Nha-VM-GA/lxc/100.conf' does not exist`, 2026-10-28 ~16:22) dù config trỏ 100 → host hiện **không clone được**. Cần `rebuild-template.sh` (mục 9 bước 5). ⚠️ chưa rõ template bị xóa khi nào |
| Build template 2026-10-28 (lần 1) | ✅ **treo** ở `add-apt-repository -y ppa:mozillateam/ppa` (template VMID **100** — nextid dùng lại 100; `ps` trong LXC chỉ còn tiến trình này, không có `apt`/`dpkg`). Mạng ra vẫn được nhưng Launchpad chậm ~5s/request (`curl` từ LXC: `api.launchpad.net` 200 / 5,7s; Google 0,4s; từ Mac cũng 4,5s). Sửa `master.sh` (commit `cae4307` trên `1x5`, release **`v0.0.6.1x5.1`**): bỏ `add-apt-repository`, tự lấy key qua `https://api.launchpad.net/devel/~mozillateam/+archive/ubuntu/ppa?ws.op=getSigningKeyData` (`curl` timeout 15/60s, retry ×3) + `sources.list.d/mozillateam-ppa.list` `signed-by`; lỗi thì dừng build. ✅ API `devel` trả key (fingerprint archive `738BEB9321D1AAEC13EA9391AEBDF4819BE21867`), `1.0` trả 400; `bash -n` + shellcheck trên script trong container. ✅ Host: chép đè `/usr/lib/lxc-runner/master.sh` từ raw `1x5` (`grep -c getSigningKeyData` = 1, 2026-10-28 ~17:10) — gói vẫn ghi `0.0.6.1x5`; cài `0.0.6.1x5.1` để đồng bộ. ⚠️ build lại template chưa xong |
| Release `v0.0.6.1x5.1` (2026-10-28 ~17:12) | ✅ tag → `cae4307` (`1x5`), workflow success; giải nén `.deb`: Version `0.0.6.1x5.1`, `master.sh` có `getSigningKeyData`, không còn `add-apt-repository -y`, recycle/clone giữ các thay đổi 1x5. Nâng cấp từ `0.0.6.1x5`: `apt install ./lxc-runner-tools_0.0.6.1x5.1_all.deb` (config giữ nguyên, không cần `--force-confnew`) |
| Sự cố recycle 2026-10-28 tối | ✅ (journal, `fuser`, `vmstat` do user dán): lượt recycle ~20:56 clone 100 → **134** qua rsync (6,3 GB) mất ~1 giờ → chạm `TimeoutStartSec=3600` lúc 21:56, bị giết; `lvremove vm-134-disk-0` lỗi "filesystem in use" → **134 còn lại, lock `create`** (rác, cần `pct unlock 134 && pct destroy 134 --purge`). Tiến trình con `umount` (trạng thái chờ I/O) sống sót sau SIGKILL và **giữ fd lock** (`exec 9>` truyền xuống tiến trình con) → các lượt 21:59–22:15 đều "bỏ qua lượt này"; tới 22:24 `umount` tự xong. Host lúc đó: run queue 363–454 / 32 thread, idle 0–1%. ⚠️ Nguy cơ còn đó tới khi cài bản sửa (dòng "Rebuild đêm + sửa lỗi" — ngân sách thời gian lượt, timeout 2 giờ, tiến trình con không giữ lock): `MAX_CLONES_PER_RUN=5` × ~1 giờ/clone > timeout 1 giờ; tiến trình con vẫn thừa hưởng lock. Vòng xóa tay LXC 101–150 xong 18:37 (log `/root/remove-lxc-101-150.log`), không liên quan |
| Bug `Argument list too long` (2026-10-29) | ✅ journal 09:41: `common.sh: line 150: /usr/bin/jq: Argument list too long` + `recycle.sh: line 239: [: : integer expression expected` lặp mỗi ~15s. Nguyên nhân: `gh_list_runners` gộp trang bằng `jq --argjson` → danh sách runner org > 128 KB/đối số (giới hạn Linux) → trả **chuỗi rỗng mà exit 0** → recycle coi như không LXC nào có runner GitHub, `wait_online` không bao giờ thấy runner online. `lxc-runner status` (`--argjson r`) cũng hỏng cùng lý do. Sửa (commit `2f6b1d2` trên `1x5`, release **`v0.0.6.1x5.2`** — ✅ tag → `2f6b1d2`, workflow success 2026-10-29 09:53, asset `lxc-runner-tools_0.0.6.1x5.2_all.deb`; ⚠️ chưa giải nén `.deb` kiểm tra nội dung, chưa cài lên host): gộp trang qua stdin (`jq -s`), lỗi jq → return 1; `status` đọc runner qua `--slurpfile`; `wait_online` coi rỗng = 0. ✅ Test macOS với GitHub API giả lập 350 runner / 4 trang / ~290 KB: đủ 350, `ct_runners` đúng; `bash -n` sạch. ⚠️ Chưa chạy `shellcheck` và chưa tái hiện lỗi cũ trên Linux (macOS không có giới hạn 128 KB/đối số) |
| Rebuild đêm + sửa lỗi (2026-11-03, branch `1x5`: code `5e5bb39`, doc `7732fc7`) — release **`v0.0.6.1x5.3`** ✅ tag → `7732fc7`, workflow success (lint `bash -n` + `shellcheck -S error` qua), asset `lxc-runner-tools_0.0.6.1x5.3_all.deb`; ⚠️ chưa cài lên host | Thêm `NIGHTLY_REBUILD` (mục 7 "Rebuild đêm"), `RUN_TIME_BUDGET_MIN=40`, `TimeoutStartSec` 3600 → **7200**, `pct`/`pvesh`/`clone.sh` không giữ fd lock, `clone.sh` ghi `CLONED_AT`, xét LXC theo disk cao trước. **Sửa bug** `FORCE_UPDATE` không chạy từ `v0.0.6.1x5`: commit `cf7393a` đổi lời gọi thành `ct_replace` (không tồn tại) → rc 127, không LXC nào bị coi là lỗi thời. ✅ Test với `pct`/`pvesh`/GitHub API/`date` **giả lập** (bash 3.2 macOS): giờ 20/21/2/5/6; disk 49/50/51/89/92%; LXC bận → gỡ labels, lượt sau rảnh → rebuild; đang drain qua 6h → trả labels; LXC clone 2 giờ không đụng, không có `CLONED_AT` → coi đủ tuổi; `MAX_REBUILDS_PER_RUN=1`; hết thời gian lượt (rebuild, fill, LXC tắt đều dừng); dry-run; `NIGHTLY_REBUILD=0` như cũ; `NIGHTLY_HOURS` sai → exit 2; `--force-update` CORES 3≠6 → rebuild; fd 9 không tới `pct`/`pvesh`/`clone.sh`. `bash -n` sạch. ⚠️ Chưa chạy `shellcheck`, chưa test bash 5 / host thật |
| Docker NAT (2026-11-06, branch `1x5`: code `0e53341`) — release **`v0.0.6.1x5.4`** ✅ tag → `0e53341`, workflow `42201347365` success, asset `lxc-runner-tools_0.0.6.1x5.4_all.deb` (giải nén: Version `0.0.6.1x5.4`, `master.sh` không còn `"iptables":false`, có kiểm tra `lxc-nat-check`; config mẫu giống 1x5.3); ⚠️ chưa cài lên host | ✅ **Lỗi xác nhận** (run `42197077059`, repo `gravity-jenkins-automation-screenshot-v2-10-2023`, LXC `github-runner-115-20261105`): `daemon.json` `iptables:false` → Docker không tạo MASQUERADE → container trên mạng bridge (job `container:`, `github_network_*`) phân giải DNS được nhưng mọi TCP ra ngoài `Connection timed out` (6/6 job; `actions/checkout` `Connect Timeout Error`). Host LXC ra HTTPS bình thường, MTU 1500, `--network host` chạy; cùng image trên `ubuntu-latest` OK → không phải MTU/DNS. Sửa (phương án 1): `master.sh` ghi `daemon.json` = `{"storage-driver":"overlay2"}`; build template **dừng** nếu container trên mạng `bridge` và mạng tự tạo không `curl` được `github.com` + `registry.npmjs.org` hoặc không có luật MASQUERADE; `rebuild-template.sh` bước 4 kiểm tra lại sau reboot. ✅ `bash -n`; logic kiểm tra test với `docker`/`iptables` giả lập (OK / lỗi bridge / lỗi mạng riêng / thiếu MASQUERADE → exit 1, luôn dọn network + image). ⚠️ **Chưa test trên LXC thật** (Docker bật iptables trong LXC privileged), chưa build template / rollout |
| 2 runner/LXC + label VPN (2026-12-08, branch `1x5`: code `f360680`) — release **`v0.0.6.1x5.5`** ✅ tag → `f360680`, workflow `47978534831` success (lint `bash -n` + `shellcheck -S error` qua), asset `lxc-runner-tools_0.0.6.1x5.5_all.deb` (giải nén: Version `0.0.6.1x5.5`, `clone.sh` có `VPN_RUNNER_LABEL` + `LABELS=…`, `recycle.sh` có kiểm tra trùng, config mẫu `RUNNERS_PER_CT=2`, `RUNNER_LABELS=vn-gaqc-docker`, `VPN_RUNNER_LABEL=vn-vpnqc-docker`); ⚠️ chưa cài lên host | Yêu cầu của người dùng: mỗi LXC chỉ **2 runner**; runner 1 mang `vn-gaqc-docker,vn-vpnqc-docker`, runner 2 mang `vn-gaqc-docker`; LXC có runner thì có **đúng 1** runner mang `vn-vpnqc-docker`. Code: `clone.sh` thêm `VPN_RUNNER_LABEL` (mặc định `vn-vpnqc-docker`) cho runner số 1 (`RUNNERS_PER_CT=1` thì runner duy nhất mang cả hai); `RUNNER_LABELS` mặc định/mẫu còn `vn-gaqc-docker` (bỏ `test-setup`); `VPN_RUNNER_LABEL` nằm trong `RUNNER_LABELS` bị từ chối (`clone.sh` exit 1, `recycle.sh` exit 2 ngay đầu lượt — để không xóa LXC cũ rồi mới thấy clone lỗi); config mẫu `RUNNERS_PER_CT=2`. Logic drain/rebuild của `recycle.sh` không đổi: drain/trả labels đã lưu theo từng runner nên label VPN về đúng runner cũ. ✅ Test giả lập (`pct`/`pvesh`/`curl` giả, bash 3.2 macOS): `RUNNERS_PER_CT` 1/2/5 → runner `-1` có label VPN, các runner còn lại không, đúng 1 runner VPN mỗi LXC; config cũ `RUNNER_LABELS=vn-gaqc-docker,test-setup` → `test-setup` vẫn ở mọi runner; cấu hình trùng → `clone.sh` exit 1 không gọi `pct clone`, `recycle.sh` exit 2 trước khi gọi `pct`/GitHub, cấu hình hợp lệ đi qua; `jq` của `remove_labels`/`restore_labels` trên fixture 2 runner khác labels giữ đúng từng runner. ✅ Mô phỏng nhiều lượt `recycle.sh` + `clone.sh` thật với Proxmox/GitHub giả có trạng thái: chuyển 4 LXC 5 runner → 2 LXC × 2 runner, drain LXC bận rồi trả labels, rebuild sau drain (chi tiết mục 9). `bash -n` sạch. ⚠️ Chưa chạy trên host/GitHub thật, chưa cài gói. `shellcheck`: ✅ CI qua `-S error` trên `package/lxc-runner` + `package/lib/*.sh`; ⚠️ `clone.sh` không nằm trong lint của CI và chưa chạy `shellcheck` cục bộ (máy dev không có). Các bước áp dụng và rủi ro: mục 9 |
| Runner trên host (2026-10-28 ~16:22) | ✅ **49 LXC**, cả 49 `running`, 1 runner/LXC (`lxc-runner status`). Dry-run 0.0.6.1x5: không LXC nào disk đầy / thiếu runner (`Xong: rebuilt 0, removed 0 … còn 49`) |
| Tài nguyên host (2026-10-28 ~16:22) | ✅ 32 thread, load 7,10 / 7,45 / 10,27; RAM 376G: used 175, available 201; swap 6/7G; **`local-lvm2` còn 1447G / 3576G** (`pvesh`) |
| Auth GitHub trên host | ✅ **GitHub App** `gravityactionvn` (ID 1192728, Installation 63354448), key `/etc/lxc-runner/github-app.pem`: `require_token` → `mode=APP token=ghs_…` (2026-10-25 ~11:40). ⚠️ chưa ghi fingerprint key LXC; ⚠️ PAT cũ chưa thu hồi |
| Timer recycle (trước 2026-10-28) | ✅ bật, 15 phút/lượt (`systemctl list-timers` 2026-10-23). ✅ 2026-10-25 ~15:50 đang fill từ template 2/8/20: clone **186**, **187** (journal) |
| Template 100 (2026-10-25, **nay không còn**) | ✅ build lại: `github-runner-100-20261025`, **2 core / 8192 MiB / 20G** `local-lvm2` (`pct config 100`). ✅ Docker `active` + `hello-world`; Chrome 156.0.8078.47, Edge 156.0.4314.42, Firefox 158.0.1, Node v24.22.1, Playwright 1.64.1, AWS CLI 2.38.5; tarball 2.338.0; chưa có `.runner` (`pct exec 100`, ~12:20). Template cũ (3 core/16 GiB/25G) đã xóa trước khi build. `SOURCE_CONTAINER_ID=100` không đổi. ✅ clone từ template mới chạy (runner 186, 187 do fill tạo) |
| Lỗi `pct start` (2026-10-25) | ✅ `failed to connect to monitor socket` dù container vẫn lên (nghi host bận). `start_ct` (retry ×3, kiểm tra `pct status`) từ `v0.0.6` — ✅ đã cứu clone 186 trên host. Khuyên để template **tắt hẳn** (`pct stop 100; pct set 100 --onboot 0`) |
| OS host | ✅ Debian 13 (libc `2.41-12+deb13u4` trong output apt, 2026-10-23) |
| OS trong container | ✅ Ubuntu 24.04 (libc `2.39-0ubuntu8.9` trong output build template) |
| ARC (nhánh `v2`) | ⚠️ theo ghi chú 2026-10-23 sáng: k3s + ARC đang chạy, scale set `vn-gaqc-docker`, maxRunners 40. Chưa kiểm tra lại song song với 31 LXC |

## 3. Proxmox host

⚠️ Các số dưới đây lấy từ discovery 2026-10-22 (nhánh `v2`, `scripts/pve-discovery.sh`), chưa đo lại trên `master`:

- Node `GG-Nha-VM-GA`, Xeon Silver 4109T **32 thread**, 376 GiB RAM. CPU đã 76–89% bận trước khi thêm runner; RAM cấp phát ~3,6× thực.
- Mạng: `vmbr0` LAN 10.128.6.102/24; **`vmbr1`** NAT 192.168.8.1/22, DHCP 192.168.8.10–192.168.11.254 (runner LXC lấy IP DHCP ở đây). MTU đường ra ~1480.
- Storage: **`local-lvm2`** (LVM thick; ~348 GB trống lúc đo 2026-10-22, ✅ **1447G / 3576G** trống 2026-10-28) — mỗi LXC chiếm trọn `PCTSIZE`. `local-lvm` (thin) gần đầy, không dùng.
- Truy cập: chỉ qua **shell của Proxmox web UI** (không SSH từ Mac). Lệnh dài chạy trong `tmux`.

Kiểm tra lại: `nproc; free -g; uptime; pvesh get /nodes/$(hostname -s)/storage/local-lvm2/status --output-format json | jq '{avail: (.avail/1024/1024/1024|floor), total: (.total/1024/1024/1024|floor)}'`.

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
scripts/rebuild-template.sh         chạy trên host: tắt timer → build template → kiểm tra → trỏ SOURCE_CONTAINER_ID → clone thử → bật timer
.github/workflows/release-deb.yml   tag v* → lint + build + đính .deb vào Release
.github/workflows/test-runner.yml   (cũ) chạy trên label test-setup mỗi push master — xem mục 9
```

Nhánh: `master` = LXC (file này) · `v2` = k3s + ARC. Commit `7d59d3b v-optimize` đã xóa bộ công cụ cũ (Python `lxc_runner/`, `container_scripts/`, `install.sh`, monitor systemd…) — có thể xem lại bằng `git show 7d59d3b~1:<path>`.

## 5. Template & runner

`master.sh` (`lxc-runner template`) tạo LXC từ `ubuntu-24.04-standard_24.04-2`:

| Thông số | Giá trị mặc định (config) |
|---|---|
| CPU / RAM / swap | `PCT_CORES=6`, `PCT_MEMORY=16384` MiB, `PCT_SWAP=4096` MiB (từ 2026-10-28; 10-25 → 10-28: 2 / 8192 / 4096; 10-23 → 10-25: 3 / 16384 / 4096; trước 10-23: 5 / 32768 / 32768) |
| Disk | `PCTSIZE=30G` trên `PCT_STORAGE=local-lvm2` (từ 2026-10-28; trước đó 20G → 25G → 50G) |
| Runner / LXC | `RUNNERS_PER_CT=2` (file mẫu từ 2026-12-08; 2026-10-28 → 12-08: 5; trước: 1). Code mặc định 1 khi config không có key. ⚠️ Host chưa đổi — config là conffile (mục 9) |
| Mạng | `PCT_BRIDGE=vmbr1`, DHCP, firewall=1 |
| Chế độ | **privileged** (`-unprivileged 0`), `nesting=1,keyctl=1`, `lxc.cgroup2.devices.allow: a`, `lxc.cap.drop:` rỗng, TUN `/dev/net/tun` (cho Docker + OpenVPN) |
| Root | mật khẩu **khóa** (`passwd -l root`); vào shell bằng `pct enter <id>` |
| Cài sẵn | Chrome, Edge, Firefox (PPA), xvfb, Node 24 (NodeSource), Playwright + browsers, OpenVPN, Docker (`get.docker.com`, `daemon.json` `{"storage-driver":"overlay2"}` — Docker tự quản iptables/NAT; template trước 2026-11-06 có `iptables:false`, container bridge không ra internet), AppArmor tắt, AWS CLI v2, `apt upgrade`, tarball runner `v2.338.0` ở `/root/actions-runner/` |
| Cuối | `pct reboot`, in `TEMPLATE_PCTID=<id>` |

`clone.sh` (`lxc-runner clone N`): dừng template (nếu đang chạy) → `pct clone --full` → hostname `github-runner-<id>-<YYYYMMDD>` → áp `PCT_CORES/MEMORY/SWAP` nếu đặt → start → chờ DNS `api.github.com` (≤60s) → reset machine-id, khóa root → lấy registration token (1 token dùng cho cả N runner) → với mỗi runner: giải nén tarball, `config.sh --unattended --replace` (labels `RUNNER_LABELS`, thêm `VPN_RUNNER_LABEL` cho runner số 1; group `RUNNER_GROUP`), `svc.sh install`, drop-in `PATH` + `Restart=always`/`RestartSec=30` (lấy tên unit từ file `.service`) → ghi `/etc/lxc-runner-ct.env` (`TEMPLATE=<id>:<hostname template>`, `RUNNERS`, `CORES`, `MEMORY` lúc clone, `CLONED_AT=<epoch>` từ 0.0.6.1x5.3) → `onboot=1` → start lại template nếu lúc đầu đang chạy → in `NEW_PCTID=<id>`.

**Nhiều runner trong 1 LXC** (`RUNNERS_PER_CT`):

| | `RUNNERS_PER_CT=1` (kiểu cũ) | `RUNNERS_PER_CT=N>1` |
|---|---|---|
| Thư mục | `/root/actions-runner` | `/root/actions-runner-1` … `-N` |
| Tên runner GitHub | `<hostname>` | `<hostname>-1` … `-N` |
| Unit systemd | `actions.runner.Gravity-Global.<tên>.service` | N unit, mỗi runner một unit |
| Labels | 1 runner: `RUNNER_LABELS` + `VPN_RUNNER_LABEL` | runner `-1`: `RUNNER_LABELS` + `VPN_RUNNER_LABEL`; runner `-2` … `-N`: chỉ `RUNNER_LABELS` |

Recycle/status nhận runner của LXC theo tên `<hostname>` hoặc `<hostname>-<số>` → LXC cũ (1 runner) và LXC mới chạy lẫn được. Các runner trong LXC **dùng chung** CPU, RAM, disk, Docker daemon, mạng (localhost/port), `/tmp`, cache npm/Playwright — xem rủi ro ở mục 9.

- **Disk của clone = disk của template** (`pct clone --full` copy nguyên rootfs; `clone.sh` không resize). `PCTSIZE` chỉ có tác dụng khi build template. LVM không thu nhỏ được rootfs → muốn runner nhỏ hơn phải build lại template. CPU/RAM/swap thì `clone.sh` áp lại theo config ở mỗi clone.
- **Tên runner trên GitHub = hostname LXC** (hoặc `hostname-<i>`). Recycle dựa vào điều này để map LXC ↔ runner.
- `--replace`: VMID vừa xóa có thể được dùng lại ngay → cùng tên trong ngày; `--replace` thay bản đăng ký cũ thay vì lỗi.
- Labels (từ 2026-12-08): chung `vn-gaqc-docker` (`RUNNER_LABELS`) — ⚠️ trùng tên scale set ARC (mục 9); riêng runner `-1` của mỗi LXC thêm `vn-vpnqc-docker` (`VPN_RUNNER_LABEL`) → **mỗi LXC có đúng 1 runner nhận job `vn-vpnqc-docker`**. Label VPN chỉ là nhãn định tuyến job: ⚠️ repo không cấu hình gì thêm cho VPN (template chỉ cài sẵn OpenVPN + TUN, mục 5) — việc kết nối VPN do workflow đảm nhiệm. Trước 2026-12-08: `vn-gaqc-docker,test-setup` trên mọi runner.

## 6. Gói `lxc-runner-tools`

### Lệnh

| Lệnh | Việc |
|---|---|
| `lxc-runner template` | chạy `master.sh` (cache template ở `/var/lib/lxc-runner/cache`) |
| `lxc-runner clone [N]` | chạy `clone.sh` N lần |
| `lxc-runner recycle [--dry-run] [--force-update]` | dọn/rebuild/xóa/bù runner (mục 7); `--force-update` = `FORCE_UPDATE=1` cho lượt này |
| `lxc-runner status` | `Runners: N / max M LXC × K runner` + bảng VMID, disk %, GITHUB, BUSY. Một LXC nhiều runner: `online`/`offline`/`no`/`yes` khi mọi runner như nhau, ngược lại `k/n` (vd `4/5`, `2/5`). Thứ tự cột giữ nguyên (`rebuild-template.sh` đọc cột 5) |
| `lxc-runner version` | phiên bản |

`template`/`clone`/`recycle` dùng **chung lock** `/var/lib/lxc-runner/lxc-runner.lock`: `template`/`clone` chờ; `recycle` gặp lock thì log `Đang có recycle/clone/template khác chạy — bỏ qua lượt này` và thoát (✅ thấy lúc 16:45 khi đang build template).

### Config `/etc/lxc-runner/lxc-runner.env`

Giá trị trong bảng là file mẫu của repo (2026-10-28). Code dùng mặc định cũ khi key **không có** trong file (`RUNNERS_PER_CT=1`, `FORCE_UPDATE=0`, `MAX_REBUILDS_PER_RUN=1`, `MAX_CLONES_PER_RUN=2`, `FILL_TO_MAX=0`) → config cũ trên host chạy y như 0.0.6. **Ngoại lệ từ 2026-12-08:** `VPN_RUNNER_LABEL` mặc định `vn-vpnqc-docker` (không phải "tắt") → config cũ thiếu key này vẫn cho runner `-1` thêm label đó; không có công tắc tắt (đặt rỗng cũng rơi về mặc định).

Định dạng `KEY=VALUE`, đọc nguyên văn (không `eval`). **Biến môi trường khi chạy lệnh ghi đè file** (vd `PCT_CORES=6 lxc-runner clone`). Mỗi lần chạy đọc lại file → sửa xong **không cần restart** gì.

| Nhóm | Key (mặc định) |
|---|---|
| GitHub auth | **App** (khuyên dùng, từ bản kế tiếp sau 0.0.4): `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PRIVATE_KEY_FILE=/etc/lxc-runner/github-app.pem` — đặt `GITHUB_APP_ID` thì dùng App. **PAT** (dự phòng): `GITHUB_TOKEN` (classic, `admin:org`) |
| GitHub | `ORGNAME=Gravity-Global`, `RUNNER_GROUP=VN-Team`, `RUNNER_LABELS=vn-gaqc-docker` (mẫu từ 2026-12-08; trước: `vn-gaqc-docker,test-setup`), `VPN_RUNNER_LABEL=vn-vpnqc-docker` (từ 2026-12-08; không được nằm trong `RUNNER_LABELS`), `GITHUB_RUNNER_URL` (v2.338.0) |
| Template | `SOURCE_CONTAINER_ID=100`, `TEMPL_URL`, `PCTSIZE=30G`, `PCT_CORES=6`, `PCT_MEMORY=16384`, `PCT_SWAP=4096`, `RUNNERS_PER_CT=2` (mẫu từ 2026-12-08; trước: 5), `PCT_STORAGE=local-lvm2`, `PCT_BRIDGE=vmbr1` |
| Recycle | `DRY_RUN=0`, `DISK_THRESHOLD=90`, `CLEANUP=1`, `CLEAN_TARGET=80`, `MAX_REBUILDS_PER_RUN=3`, `MAX_RUNNERS=30` (**số LXC**, không phải số runner GitHub; rỗng = không giới hạn), `FILL_TO_MAX=1`, `MAX_CLONES_PER_RUN=5`, `FORCE_UPDATE=0`, `MAX_DRAINING=` (rỗng = `MAX_REBUILDS_PER_RUN`), `SKIP_TAG=lxc-runner-skip`, `REBUILD_HOURS=` (vd `1-6`), `LXC_IDS=` (vd `101,102`), `LXC_NAME_PATTERN=^github-runner-`, `STORAGE_MARGIN_GB=10`, `RUN_TIME_BUDGET_MIN=40` (từ 0.0.6.1x5.3; code mặc định 40) |
| Rebuild đêm (từ 0.0.6.1x5.3) | `NIGHTLY_REBUILD=1` (code mặc định **0** = tắt), `NIGHTLY_HOURS=21-6`, `NIGHTLY_DISK_THRESHOLD=50`, `NIGHTLY_MIN_AGE_HOURS=12` |
| Thông báo | `SLACK_WEBHOOK_URL`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` (rỗng = chỉ log) |

### Timer

`OnCalendar=*:0/15` (phút :00 :15 :30 :45, trễ ≤1 phút), `OnBootSec=10min`, `Persistent=true`. Không chạy chồng. Đổi lịch: `systemctl edit lxc-runner-recycle.timer` → `[Timer]` / `OnCalendar=` / `OnCalendar=*:0/30`.

## 7. Recycle — thuật toán

Chỉ xét LXC tên khớp `LXC_NAME_PATTERN`, **trừ** template `SOURCE_CONTAINER_ID` và LXC gắn tag `SKIP_TAG`. **Tổng** = số LXC đó (kể cả đang tắt), so với `MAX_RUNNERS`. Không đọc được GitHub API → dừng cả lượt. "Runner bận" = **bất kỳ** runner nào của LXC `busy` trên GitHub, hoặc có `Runner.Worker` trong LXC.

**LXC cần xử lý** = đang chạy và (disk ≥ `DISK_THRESHOLD` **hoặc** cần thay). **Cần thay** = lỗi thời khi `FORCE_UPDATE=1`, **hoặc thiếu runner**, **hoặc đến hạn rebuild đêm** (dưới). LXC được xét theo disk % giảm dần (từ 0.0.6.1x5.3; trước đó theo VMID) → giới hạn mỗi lượt dành cho LXC đầy nhất.

**Rebuild đêm** (`NIGHTLY_REBUILD=1`, từ 0.0.6.1x5.3) — đến hạn khi đủ cả:
- giờ hiện tại trong `NIGHTLY_HOURS` (`21-6` = 21:00–05:59, vắt qua nửa đêm);
- `NIGHTLY_DISK_THRESHOLD` < disk < `DISK_THRESHOLD` (vd 51–89%; ≥ 90% đi luồng disk đầy như cũ, có dọn trước);
- `CLONED_AT` trong `/etc/lxc-runner-ct.env` cách đây ≥ `NIGHTLY_MIN_AGE_HOURS` giờ → mỗi LXC tối đa 1 lần/đêm, không lặp vô hạn nếu LXC mới đã > ngưỡng. LXC clone trước 0.0.6.1x5.3 (không có `CLONED_AT`) coi như đủ tuổi. Đọc file chỉ khi disk vượt ngưỡng.

Đến hạn → luồng "cần thay": bận thì gỡ labels chờ job xong qua các lượt (như disk đầy), rảnh thì rebuild **không dọn trước**; tổng > max thì xóa. Tính chung `MAX_REBUILDS_PER_RUN`, vẫn phải trong `REBUILD_HOURS` nếu đặt, và trong ngân sách thời gian lượt. Không có chu kỳ riêng: xét ở mỗi lượt timer 15 phút. Tới 06:00 LXC đang drain mà chưa rebuild → lượt sau không còn cần thay → trả labels. Ước tính: 3 LXC/lượt, khoảng 10 lượt cho 30 LXC khi clone ~5 phút; host quá tải thì chậm hơn nhiều.

**Thiếu runner** (luôn bật, kể cả `FORCE_UPDATE=0`) — vd LXC 5 runner chỉ còn 4 online:
1. Runner process chết → systemd tự start lại sau 30s (`Restart=always`, LXC clone từ 0.0.6.1x5; unit gốc của `svc.sh` **không** có, runner chết là nằm im tới khi reboot).
2. Recycle so số runner **online** trên GitHub với số thư mục `/root/actions-runner*/.runner` trong LXC (đủ `RUNNERS_PER_CT` online thì không exec). Thiếu → lượt này `systemctl start` mọi unit runner (unit đang chạy không bị ảnh hưởng, job không bị cắt), ghi `/var/lib/lxc-runner/degraded.list`.
3. Lượt sau (15 phút) **vẫn thiếu** → thay cả LXC theo luồng rebuild (drain chờ job xong như mục dưới, tính `MAX_REBUILDS_PER_RUN`; tổng > max thì xóa). Trường hợp điển hình: đăng ký runner bị xóa trên GitHub, thư mục runner hỏng.
- Thay cả LXC chứ không đăng ký lại riêng runner hỏng: dùng lại luồng rebuild đã có; đổi lại phải chờ cả LXC rảnh (các runner còn lại bị gỡ labels trong lúc chờ).
- Không bắt được: runner online nhưng không nhận job (vd mất labels), và LXC có nhiều runner hơn `RUNNERS_PER_CT` hiện tại mà vẫn ≥ `RUNNERS_PER_CT` online.
- Runner offline thoáng qua (auto-update, mất mạng ngắn) chỉ bị start lại 1 lần (vô hại); 2 lượt liên tiếp mới thay. Dry-run không ghi `degraded.list`.
- LXC **tắt hẳn** → luồng "LXC đang tắt" (dưới). Tổng LXC < `MAX_RUNNERS` → fill.

**Lỗi thời** (chỉ khi `FORCE_UPDATE=1` / `--force-update`): `/etc/lxc-runner-ct.env` trong LXC khác config hiện tại ở một trong `TEMPLATE` (= `<SOURCE_CONTAINER_ID>:<hostname template>`), `RUNNERS` (= `RUNNERS_PER_CT`), `CORES` (= `PCT_CORES`), `MEMORY` (= `PCT_MEMORY`).
- LXC tạo trước 0.0.6.1x5 không có file → **luôn lỗi thời**.
- Build lại template (VMID mới hoặc ngày mới trong hostname) → mọi LXC lỗi thời; disk theo template nên đổi `PCTSIZE` cũng phải build lại template. ⚠️ Build lại **cùng VMID, cùng ngày** thì không phát hiện được.
- So với giá trị **ghi lúc clone**, không đọc CPU/RAM thực tế của Proxmox → `pct set` tay không làm LXC thành lỗi thời và không gây rebuild lặp.
- `pct exec` lỗi (LXC đang khởi động…) → bỏ qua lượt đó, không coi là lỗi thời.
LXC cần thay + rảnh → drain → rebuild (tổng > max: xóa không thay), **không dọn**. Tính chung giới hạn `MAX_REBUILDS_PER_RUN` (kể cả xóa), tôn trọng `REBUILD_HOURS`.

**Drain giữ qua nhiều lượt** (`/var/lib/lxc-runner/draining.list`): LXC cần xử lý mà đang bận → gỡ custom labels của mọi runner trong LXC (job đang chạy vẫn chạy tiếp, không nhận job mới), ghi lại labels **theo từng runner** (id → labels; nên `vn-vpnqc-docker` trả về đúng runner đã có, không lan sang runner khác); các lượt sau rảnh thì xử lý luôn, không còn cần xử lý (vd tắt `FORCE_UPDATE`) thì trả labels. Tối đa `MAX_DRAINING` LXC drain cùng lúc (mỗi LXC mất `RUNNERS_PER_CT` runner trong lúc chờ). Lỗi thời chỉ bắt đầu drain khi còn lượt rebuild và trong khung giờ. Thay đổi so với 0.0.6: LXC 1 runner disk đầy + bận trước đây chỉ bỏ qua, nay cũng bị gỡ labels chờ job xong.

**LXC đang chạy, cần xử lý:**
1. Không có `/root/actions-runner*/.runner` → bỏ qua (template, LXC hỏng).
2. Bận → drain giữ qua nhiều lượt (trên), hoặc bỏ qua khi hết chỗ `MAX_DRAINING`.
3. `DRY_RUN=1` → chỉ log.
4. **Drain**: gỡ custom labels trên GitHub → chờ `DRAIN_WAIT` (20s) → kiểm tra bận lại (bận thì giữ drain nếu còn chỗ, không thì trả labels) → stop mọi runner service. Đã drain từ lượt trước thì stop luôn.
5. **Tổng > `MAX_RUNNERS`** → gỡ đăng ký + xóa LXC, **không dọn, không clone**.
6. **Tổng ≤ `MAX_RUNNERS`**, không lỗi thời → dọn (`docker system prune -af`, `docker volume prune`, `/root/actions-runner*/_work/*` trừ `_tool`/`_actions`, `apt-get clean`, journal 100M, cache npm, `/tmp` >1 ngày). Disk < `CLEAN_TARGET` → start runner, trả labels, xong.
7. Vẫn đầy → rebuild (tối đa `MAX_REBUILDS_PER_RUN`/lượt, trong `REBUILD_HOURS` nếu đặt):
   - storage đủ (template maxdisk + `STORAGE_MARGIN_GB`): clone mới → chờ **đủ `RUNNERS_PER_CT` runner** online (`ONLINE_WAIT` 180s) → gỡ đăng ký mọi runner + xóa cũ; lỗi thì giữ cũ.
   - không đủ: gỡ đăng ký + xóa cũ → clone mới.

**LXC đang tắt** — chỉ xử lý khi đủ cả: tắt **2 lượt liên tiếp** (lưu ở `/var/lib/lxc-runner/stopped.list`, theo `vmid:tên`), **không bị lock** Proxmox, **có runner cùng tên trên GitHub** (chặn xóa nhầm template cũ). Khi đó gỡ đăng ký + xóa; tổng ≤ max thì clone thay.

**Bù số lượng** — `FILL_TO_MAX=1` và tổng < `MAX_RUNNERS`: cuối lượt clone thêm ≤ `MAX_CLONES_PER_RUN` (kiểm tra storage trước mỗi clone). Bỏ qua khi đặt `LXC_IDS`.

**Giới hạn mỗi lượt** (theo loại hành động, không phải "1 việc mỗi lượt"):

| Hành động | Giới hạn | Mặc định |
|---|---|---|
| Fill (tạo mới cho đủ max) | `MAX_CLONES_PER_RUN` | 2 |
| Rebuild / thay thế (đầy disk, lỗi thời, thiếu runner, hoặc LXC tắt khi tổng ≤ max) | `MAX_REBUILDS_PER_RUN` | 1 |
| Xóa không thay vì lỗi thời / thiếu runner (tổng > max) | `MAX_REBUILDS_PER_RUN` (chung) | 1 |
| Xóa không thay vì disk đầy (tổng > max) | không giới hạn | — |
| LXC drain chờ job xong | `MAX_DRAINING` | = `MAX_REBUILDS_PER_RUN` |
| Dọn disk | không giới hạn | — |

Mỗi clone ~3 phút (copy ~6,1 GB, 1 runner) — ⚠️ chưa đo với 5 runner (ước ~4–5 phút); ✅ host quá tải 2026-10-28: ~1 giờ (mục 2). Từ 0.0.6.1x5.3: quá `RUN_TIME_BUDGET_MIN` (40 phút) kể từ đầu lượt thì không bắt đầu rebuild / clone thay LXC tắt / fill mới (để lượt sau; LXC disk đầy đã drain thì trả labels); `TimeoutStartSec=7200` (40 phút + 1 clone chậm). Trước đó `TimeoutStartSec=3600` và không có ngân sách → lượt bị giết giữa chừng, để lại LXC clone dở. `pct`/`pvesh`/`clone.sh` chạy với fd lock đã đóng (`9>&-`) → tiến trình con kẹt sau khi lượt bị giết không giữ lock; LXC clone dở có lock Proxmox (`create`/`disk`) nên recycle vẫn bỏ qua. Lượt dài hơn 15 phút thì các lượt trùng giờ tự bỏ qua (lock). `lxc-runner clone N` chạy tay không bị giới hạn mỗi lượt.

**Xóa LXC** = `DELETE /orgs/Gravity-Global/actions/runners/{id}` cho mọi runner của LXC + `pct stop` + `pct destroy --purge` (xóa config, rootfs trên `local-lvm2`, khỏi backup/replication/HA).

**Không bao giờ:** tự bật LXC đang tắt; xóa LXC thừa (tổng > max) khi disk chưa đầy **và** không cần thay; đụng LXC đang có job; đụng template / LXC có tag skip / VM khác.

Chạy thử một vòng đầy đủ trên 1 runner rảnh:
`DRY_RUN=0 DISK_THRESHOLD=1 CLEAN_TARGET=1 LXC_IDS=<id> lxc-runner recycle`

Xem trước force update: `lxc-runner recycle --dry-run --force-update` (in lý do lỗi thời từng LXC, không thay đổi gì).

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

- ⏳ **Áp dụng cấu hình 6 core / 16 GiB / 30G × 5 runner × 30 LXC** (quyết định 2026-10-28, chưa làm):
  0. ✅ Release `v0.0.6.1x5` từ branch `1x5` (2026-10-28). Code mới chỉ có trên `1x5`: tag phải trỏ commit của `1x5` (tạo release trên web thì chọn Target = `1x5`, không phải `master`).
  1. Đo host + ghi trạng thái hiện tại (`lxc-runner status`, config, lệnh mục 3) → chọn `MAX_RUNNERS` khởi đầu.
  2. Tắt timer, chờ service `inactive`.
  3. Backup config → `curl -fLO https://github.com/ynguyengravity/setup-github-runner/releases/download/v0.0.6.1x5/lxc-runner-tools_0.0.6.1x5_all.deb` → `apt install -o Dpkg::Options::=--force-confnew ./lxc-runner-tools_0.0.6.1x5_all.deb` → `chmod 600` → `diff` với backup.
  4. Sửa config: `FORCE_UPDATE=0`, `MAX_RUNNERS` theo bước 1, `SOURCE_CONTAINER_ID` đúng template hiện có. **Không** `lxc-runner clone` tay lúc này (sẽ ra LXC 6/16/5 runner trên template 20G cũ).
  5. `rebuild-template.sh` (tải bản mới từ branch `1x5`: `https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/1x5/scripts/rebuild-template.sh`) trong `tmux` → script tự bật lại timer ở cuối. Sau đó `pct stop <template mới>; pct set <template mới> --onboot 0`.
  6. Kiểm tra LXC clone thử: 5 runner online trên GitHub, `/etc/lxc-runner-ct.env`, `Restart=always`.
  7. Thử workflow nặng nhất ≥ 5 job song song trên riêng LXC thử (label tạm, vd `lxc5-test`) — mục rủi ro workflow bên dưới.
  8. `lxc-runner recycle --dry-run --force-update` → ổn thì `FORCE_UPDATE=1`.
  9. Theo dõi journal, `status`, `uptime`/`free -g`; mỗi lượt thay ≤ `MAX_REBUILDS_PER_RUN` LXC.
  10. Xong: xóa template cũ (đang chiếm 1 chỗ trong `MAX_RUNNERS`), ghi ✅ vào mục 2, tăng dần `MAX_RUNNERS`.
  - **Quay lại cấu hình cũ** (giữ gói 0.0.6.1x5, dùng force update theo chiều ngược): tắt timer → config `SOURCE_CONTAINER_ID=100`, `RUNNERS_PER_CT=1`, `PCT_CORES=2`, `PCT_MEMORY=8192`, `FORCE_UPDATE=1` → bật timer. Cần giữ template 100 tới khi chắc chắn. Không hạ về 0.0.6: bản cũ không nhận ra runner `<hostname>-<i>`.
- ⏳ **Chuyển sang 2 runner/LXC + label VPN** (yêu cầu 2026-12-08; code `f360680`, release `v0.0.6.1x5.5`, chưa cài; host chưa đổi):
  - Config host là conffile và file mẫu đổi → `apt install` **hỏi** về `lxc-runner.env`: chọn **N** (giữ config đang chạy, mục 10.B bước 4), rồi **sửa tay** `/etc/lxc-runner/lxc-runner.env`: `RUNNERS_PER_CT=2`, `RUNNER_LABELS=vn-gaqc-docker` (bỏ `test-setup`; để nguyên thì runner vẫn mang `test-setup`). `VPN_RUNNER_LABEL` không cần ghi (code mặc định `vn-vpnqc-docker`). Cài gói mà **chưa** sửa config thì LXC clone mới vẫn là 5 runner, riêng runner `-1` đã có thêm label VPN.
  - LXC hiện có (5 runner, labels cũ) lỗi thời vì `RUNNERS` 5 ≠ 2 → `FORCE_UPDATE=1` thay dần (quy trình mục 10; không cần build lại template). Tổng LXC > `MAX_RUNNERS` thì LXC bị xóa không clone thay — các LXC bị xóa đi **trước**, rồi mới tới lượt thay phần còn lại. ✅ Mô phỏng (Proxmox/GitHub giả, `recycle.sh` + `clone.sh` **thật**, bash 3.2): 4 LXC × 5 runner, `MAX_RUNNERS=2`, `MAX_REBUILDS_PER_RUN=3` → lượt 1 xóa 2 LXC (disk cao nhất trước) + thay 1, LXC thứ 4 "chờ lượt rebuild sau"; lượt 2 thay nốt; lượt 3 không làm gì (LXC mới `RUNNERS=2` không bị coi lỗi thời, không rebuild lặp); GitHub còn 4 runner, mỗi LXC đúng 1 runner VPN, đăng ký cũ đã bị xóa. Drain LXC bận: gỡ labels từng runner, trả lại đúng (`-1` có VPN, `-2` không); drain xong disk vẫn đầy → rebuild ra LXC mới đúng labels.
  - ⚠️ **Khoảng trống label VPN**: runner `vn-vpnqc-docker` chỉ có trên LXC **mới** → job `runs-on: vn-vpnqc-docker` nằm hàng đợi tới khi có LXC mới đầu tiên. Mỗi lần xóa cũng tính vào `MAX_REBUILDS_PER_RUN`, nên giảm 30 → 10 LXC với 3/lượt thì ~7 lượt (≈ 1h45 nếu LXC đều rảnh, lâu hơn nếu bận) trôi qua trước lượt clone đầu tiên (ước tính từ logic, mô phỏng chỉ có 4 LXC). Giảm khoảng trống: sau khi cài gói + sửa config, chạy `lxc-runner clone 1` (hoặc 2) **trước** khi bật `FORCE_UPDATE=1`.
  - ⚠️ **Thiết kế, chưa kiểm chứng với workflow thật**: (1) job `vn-gaqc-docker` cũng có thể rơi vào runner `-1` → job VPN có thể phải chờ dù runner `-2` đang rảnh; số slot VPN = số LXC, không phải số runner. (2) 2 runner chung 1 LXC **chung network namespace**: nếu job VPN bật OpenVPN (template có OpenVPN + TUN) thì route/DNS đổi cho cả LXC, job chạy song song trên runner `-2` cũng đi qua VPN. Chưa biết workflow dùng VPN ra sao → nên thử 1 job VPN chạy cùng 1 job thường trên cùng LXC trước khi thay hàng loạt.
  - ⚠️ `FORCE_UPDATE` chỉ so `TEMPLATE`/`RUNNERS`/`CORES`/`MEMORY` (mục 7), **không so labels** → đổi `RUNNER_LABELS`/`VPN_RUNNER_LABEL` về sau không tự thay LXC đã clone (phải sửa labels trên GitHub, hoặc kèm đổi một giá trị được so). Chưa thêm `LABELS` vào `/etc/lxc-runner-ct.env`.
  - Kiểm tra sau khi thay: mỗi LXC mới đúng 1 runner VPN. ✅ `jq` chạy đúng trên dữ liệu mẫu; ⚠️ phần `source`/`gh_list_runners` chưa chạy trên host:
    ```bash
    source /usr/lib/lxc-runner/common.sh; load_config; gh_auth_refresh
    gh_list_runners | jq --arg l "${VPN_RUNNER_LABEL:-vn-vpnqc-docker}" '
      map(select(.name | test("^github-runner-[0-9]+-[0-9]{8}(-[0-9]+)?$")))
      | group_by(.name | capture("^(?<ct>github-runner-[0-9]+-[0-9]{8})").ct)
      | map({ct: (.[0].name | capture("^(?<ct>github-runner-[0-9]+-[0-9]{8})").ct), runners: length,
             vpn: (map(select(.labels | map(.name) | index($l))) | length)})
      | map(select(.vpn != 1))'     # in LXC lệch; [] = mọi LXC có đúng 1 runner VPN. LXC cũ chưa thay hiện vpn=0
    ```
  - Rủi ro dùng chung 1 LXC (port, Docker, `/tmp`, disk — các mục dưới) giảm khi 2 runner nhưng không hết; `test-runner.yml` (`runs-on: test-setup`) vốn không chạy được (repo cá nhân) nên không bị ảnh hưởng khi `test-setup` biến mất.
- ⚠️ **Tài nguyên host cho 30 LXC × 6/16/30** (CPU/RAM theo số đo 2026-10-22 nhánh `v2`; 2026-10-28 load 7–10, RAM used 175/376G với 49 LXC 1 runner phần lớn rảnh):
  - CPU: 30 × 6 = **180 vCPU** trên **32 thread** (gấp 5,6 lần), host đã bận 76–89% từ trước. Đo nhánh `v2`: job browser ~1,2 thread → host chạy nhanh được khoảng **15–25 job** cùng lúc, không phải 150.
  - RAM: 30 × 16 GiB = **480 GiB** > **376 GiB** vật lý (chưa kể VM khác). Nhiều LXC dùng hết RAM cùng lúc → OOM trên host.
  - Disk: 30 × 30G + template 30G = **930G** trên `local-lvm2` (LVM thick, chiếm đủ dung lượng) — ✅ đủ: còn **1447G** (2026-10-28). Fill dừng khi hết chỗ; rebuild khi hết chỗ chuyển sang "xóa trước, clone sau".
  - Kiểm tra: lệnh ở mục 3. Chưa đủ thì giảm `MAX_RUNNERS` (vd bắt đầu từ 6–8) và tăng dần theo `uptime`.
- ⚠️ **Tương thích workflow khi 5 runner chung 1 LXC** (chưa test): các job chạy song song chung network namespace, Docker daemon, `/tmp`, `$HOME`:
  - port cố định (dev server `localhost:3000`, `ports: 5432:5432` trong compose…) → job thứ hai lỗi `address already in use`;
  - `docker compose` không đặt `-p`: tên project mặc định = tên thư mục = tên repo → 2 job cùng repo trong 1 LXC đụng container/network của nhau; `container_name:` cố định cũng đụng;
  - job tự chạy `docker system prune` / `docker rm -f $(docker ps -aq)` → xóa container của job khác;
  - `Xvfb :99` cố định, file cố định trong `/tmp`, `~/.aws`, `~/.npmrc` ghi đè lẫn nhau.
  Cách kiểm tra: chạy workflow nặng nhất với `max-parallel` ≥ 5 lên 1 LXC mới. Không ổn thì dùng `RUNNERS_PER_CT=1` với LXC nhỏ hơn, hoặc sửa workflow (port động, `COMPOSE_PROJECT_NAME=${{ github.run_id }}-${{ github.job }}`).
- ⚠️ Disk **30G chung cho 5 runner** (~6G/runner): template đã chiếm ~6,1G; mỗi runner có `_work` + Docker image/volume riêng → đầy nhanh hơn LXC 1 runner. `DISK_THRESHOLD=90` → xử lý khi dùng ≥ 27G. Job nào cần nhiều disk (image Docker lớn, build artifact) có thể làm đầy disk giữa job → job lỗi `No space left on device`. Theo dõi `lxc-runner status` cột DISK những ngày đầu. LXC 5 runner ít khi rảnh hẳn → dọn/rebuild phụ thuộc drain qua nhiều lượt (mất 5 runner/LXC trong lúc chờ).

- ⚠️ **Runner `MAY` cũ** (30 LXC tắt từ 2026-10-23, timer thay ~1/lượt): kiểm tra đã hết chưa (`pct list | grep MAY`). Còn thì timer vẫn xử lý theo luồng "LXC đang tắt" (mục 7), không phụ thuộc `FORCE_UPDATE`. 102 từng bị GitHub báo `busy` dù đã tắt → nếu kẹt: `pct destroy 102 --purge` + xóa runner trên trang Runners.
- Log: `[237B blob data]` trong journal là progress bar của `curl` trong `clone.sh` (có thể thêm `-s`). `memory peak ~12G` của service là page cache do rsync khi clone, không phải RAM bị giữ.
- ⚠️ **Trùng label với ARC**: `RUNNER_LABELS` chứa `vn-gaqc-docker` = tên scale set ARC → job chia giữa LXC và ARC nếu ARC còn chạy. (Đã quyết định để nguyên — 2026-10-23.)
- ✅ **Docker `iptables:false`** → container trên mạng bridge **không ra được internet** (xác nhận 2026-11-06, mục 2 dòng "Docker NAT"). Đã sửa trên `1x5` (phương án 1: bỏ `iptables:false`). Release `v0.0.6.1x5.4`. Còn mở: ⚠️ test trên LXC thật, cài gói, build template, thay dần LXC bằng `FORCE_UPDATE=1` — chỉ vá LXC đang chạy không đủ vì rebuild/fill clone lại từ template. Phương án dự phòng nếu Docker không chạy được với iptables trong LXC: giữ `iptables:false` + unit systemd oneshot thêm MASQUERADE cho `172.16.0.0/12` (và `192.168.0.0/16` nếu Docker cấp dải đó). Từ nay `docker build` không cần `--network host`.
- **Workflow `test-runner.yml`**: ✅ nhiều lượt `queued` mãi (2026-10-23, `gh run list`); mỗi push master thêm 1 lượt. Nguyên nhân: repo này là repo **cá nhân** (`ynguyengravity/…`), runner của org `Gravity-Global` không phục vụ repo ngoài org → `runs-on: test-setup` không bao giờ có runner. Workflow còn giả định user `test` (runner chạy root). Cần hủy run + bỏ trigger `push` (hoặc xóa workflow).
- **Release có file zip thừa**: ✅ `v0.0.2`–`v0.0.4` có `lxc-runner-tools.zip` (bên trong là bản `0.0.0+master`) cạnh file `.deb` đúng. **Chỉ cài `.deb`.**

## 10. Quy trình release & cài

Thay `VER` bằng phiên bản (vd `0.0.6.1x5.3`). Code LXC 5 runner chỉ có trên branch **`1x5`** → tag phải trỏ commit của `1x5`, raw URL dùng `/1x5/`.

### A. Build `.deb` (máy dev)

1. Sửa code + cập nhật file này (mục 2, mục liên quan) trong **cùng** commit → `bash -n package/lxc-runner package/lib/*.sh lxc_create_github_actions_runner.*.sh` → test giả lập nếu đổi logic recycle.
2. `git checkout 1x5 && git commit && git push origin 1x5`.
3. Tag đúng commit vừa push: `git tag vVER && git push origin vVER`. Workflow `release-deb.yml` (GitHub-hosted) chạy `bash -n` + `shellcheck -S error` → build → đính `lxc-runner-tools_VER_all.deb` vào Release. Không upload tay, **không** dùng file zip artifact.
4. Kiểm tra: `gh run list --workflow release-deb.yml --limit 1` = `success`; `git ls-remote --tags origin vVER` = commit trên `1x5`; `gh release view vVER` có file `.deb`. Tag trỏ nhầm → `git tag -f vVER <commit> && git push -f origin vVER`, xóa asset cũ trên Release, chạy lại workflow.
5. Ghi release vào mục 2 (tag → commit, workflow, asset) — ⚠️ cho tới khi cài lên host.

### B. Cài trên Proxmox (Proxmox web shell, root)

1. **Tải + kiểm tra gói** (thư mục `/tmp` để `_apt` đọc được, không báo `unsandboxed`):
   ```bash
   cd /tmp
   curl -fLO https://github.com/ynguyengravity/setup-github-runner/releases/download/vVER/lxc-runner-tools_VER_all.deb
   dpkg-deb -f lxc-runner-tools_VER_all.deb Version                 # = VER
   dpkg-deb --fsys-tarfile lxc-runner-tools_VER_all.deb | tar -xO ./usr/lib/lxc-runner/recycle.sh | grep -c <chuỗi đặc trưng của bản mới>
   ```
2. **Dừng timer, chờ lượt đang chạy xong** (không cài đè giữa lượt clone):
   ```bash
   systemctl stop lxc-runner-recycle.timer
   systemctl is-active lxc-runner-recycle.service    # lặp tới khi "inactive" hoặc "failed"
   fuser -v /var/lib/lxc-runner/lxc-runner.lock      # trống = không ai giữ lock
   ```
3. **Backup config**: `cp -p /etc/lxc-runner/lxc-runner.env /root/lxc-runner.env.bak.$(date +%Y%m%d)`
4. **Cài**: `apt install ./lxc-runner-tools_VER_all.deb`
   - File mẫu đổi so với bản trước → dpkg hỏi `lxc-runner.env`: chọn **N** (giữ config đang chạy); bản mẫu mới nằm ở `/etc/lxc-runner/lxc-runner.env.dpkg-dist`.
   - Mẫu không đổi → không hỏi, config giữ nguyên.
   - `postinst`: `chmod 600` config, `systemctl daemon-reload` (áp unit mới, vd `TimeoutStartSec`). Timer **giữ trạng thái tắt** từ bước 2.
5. **Thêm key mới vào config** (code mặc định = tắt/hành vi cũ khi thiếu key):
   ```bash
   diff /etc/lxc-runner/lxc-runner.env /etc/lxc-runner/lxc-runner.env.dpkg-dist   # dòng ">" = key mới / giá trị mẫu
   nano /etc/lxc-runner/lxc-runner.env      # chép key cần dùng; sửa xong không cần restart gì
   rm -f /etc/lxc-runner/lxc-runner.env.dpkg-dist
   ```
6. **Kiểm tra**:
   ```bash
   lxc-runner version                                   # = VER
   systemctl cat lxc-runner-recycle.service | grep Timeout   # drop-in tay (service.d/*.conf) ghi đè unit gói
   lxc-runner status | head -15                         # có cột GITHUB/BUSY, không lỗi
   lxc-runner recycle --dry-run 2>&1 | tail -30         # không ERROR / "line N:"; xem LXC nào sẽ bị xử lý
   ```
   Tính năng theo khung giờ (vd rebuild đêm 21-6) → chạy dry-run **trong** khung giờ đó.
7. **Bật timer + theo dõi lượt thật đầu tiên**:
   ```bash
   systemctl start lxc-runner-recycle.timer
   systemctl list-timers 'lxc-runner*' --no-pager       # NEXT = :00/:15/:30/:45 kế tiếp
   journalctl -fu lxc-runner-recycle                    # tới dòng "Xong: rebuilt …"
   ```
8. **Dọn**: `rm -f /tmp/lxc-runner-tools_*.deb`; LXC lock `create` sót lại từ lượt bị giết (`pct list`): `pct unlock <id> && pct destroy <id> --purge` khi chắc không có clone nào đang chạy.
9. **Ghi kết quả vào mục 2** (✅ + ngày giờ + bằng chứng: `lxc-runner version`, dòng journal, `status`) → commit `1x5`.

### C. Quay lại bản trước

Tắt timer, chờ `inactive` → tải `.deb` bản cũ → `apt install --allow-downgrades ./lxc-runner-tools_<cũ>_all.deb` → `cp -p /root/lxc-runner.env.bak.<ngày> /etc/lxc-runner/lxc-runner.env` → `lxc-runner recycle --dry-run` → bật timer. Không hạ xuống dưới `0.0.6.1x5` khi còn LXC 5 runner (bản cũ không nhận runner `<hostname>-<i>`).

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
lxc-runner recycle --dry-run --force-update   # LXC nào lỗi thời, vì sao
cat /var/lib/lxc-runner/draining.list         # LXC đang gỡ labels chờ job xong
cat /var/lib/lxc-runner/degraded.list         # LXC thiếu runner online ở lượt trước
journalctl -u lxc-runner-recycle --since today --no-pager | grep -E "Recycle:|Runners:|WARN|Fill|Drain|Xong"
systemctl list-timers 'lxc-runner*' --no-pager
pct set <id> --tags lxc-runner-skip          # cấm script đụng vào LXC này
tmux new -s tpl; lxc-runner template          # build template
```

## 12. Nhật ký quyết định

- 2026-10-23 — review script cũ: sửa phiên bản runner lệch (clone 2.334 ↔ master 2.338), hậu tố `-27` gắn cứng, template luôn bị bật lại sau clone, `passwd -d root`, token hiện khi gõ / in ra log, tài nguyên quá lớn, `sleep` cố định thay vì chờ mạng.
- Bỏ qua có chủ đích: label `test-setup` trên runner production (bỏ khỏi file mẫu 2026-12-08, xem dưới); trùng label ARC. (Docker `iptables:false` từng nằm ở đây — bỏ 2026-11-06, xem dưới.)
- Tài nguyên template: giảm một nửa so với gốc → 3 core / 16 GiB / 25G, swap 4 GiB.
- Đóng gói `.deb` (bash) thay vì binary Go / tar.gz.
- Recycle: dọn trước rồi mới rebuild; không giới hạn khung giờ mặc định; thông báo tắt mặc định; `DRY_RUN=1` mặc định.
- Số lượng: `> max` + đầy → xóa không clone; `≤ max` + đầy → dọn/xóa + clone; `FILL_TO_MAX` (tùy chọn) để bù.
- LXC đang tắt → xóa + clone thay (với 4 điều kiện an toàn ở mục 7).
- `--replace` khi đăng ký để xử lý VMID dùng lại.
- 0.0.4: chặn env host lọt vào container.
- 2026-10-25: giảm tài nguyên runner mặc định → 2 core / 8 GiB / 20G (swap giữ 4 GiB).
- 2026-10-28: cấu hình **6 core / 16 GiB / 30G** (ban đầu 50G, giảm còn 30G cùng ngày), **5 runner/LXC**, **30 LXC** (150 runner). `MAX_RUNNERS` vẫn đếm **LXC** (giữ nghĩa cũ). Thêm `RUNNERS_PER_CT` (mặc định code 1 = kiểu cũ), `FORCE_UPDATE` + `--force-update` (thay dần LXC khác template/cấu hình; so với `/etc/lxc-runner-ct.env` ghi lúc clone, không so CPU/RAM thực tế để tránh rebuild lặp), drain giữ qua nhiều lượt (`MAX_DRAINING`), LXC thiếu runner online → start lại, 2 lượt vẫn thiếu thì thay; runner có `Restart=always`. Tương thích: LXC 1 runner cũ vẫn được nhận/dọn/xóa đúng; config thiếu key mới chạy như 0.0.6 (trừ: LXC disk đầy + bận nay bị gỡ labels chờ); cột `status` và dòng log `Runners:`/`Xong:` giữ dạng cũ. File mẫu: `MAX_REBUILDS_PER_RUN=3`, `MAX_CLONES_PER_RUN=5` (thay 10/10 chưa commit) để mỗi lượt xong trong 60 phút.
- 2026-11-03: **rebuild đêm** — 21h–6h, disk > 50%, rảnh → thay bằng LXC mới. Người dùng chọn: ngưỡng tính trên disk **đã dùng**; LXC bận thì **gỡ labels chờ job xong** như luồng disk đầy (không bỏ qua); không dọn trước. Thêm `NIGHTLY_MIN_AGE_HOURS` (chặn rebuild lặp), dùng chung `MAX_REBUILDS_PER_RUN` (không thêm giới hạn riêng), xét theo disk giảm dần. Kèm theo (người dùng đồng ý): ngân sách thời gian lượt `RUN_TIME_BUDGET_MIN=40` + `TimeoutStartSec=7200`, tiến trình con không giữ fd lock (dựa vào lock Proxmox để không đụng LXC clone dở). Bỏ ý kiểm tra disk template lúc đầu lượt (template tắt, Proxmox không báo disk) — `NIGHTLY_MIN_AGE_HOURS` đã chặn lặp.
- 2026-11-06: **Docker NAT** — job `container:` trên LXC không ra internet do `iptables:false` (xác nhận qua run `42197077059`). Chọn phương án 1: bỏ `iptables:false`, để Docker tự tạo NAT (bao luôn các mạng `github_network_*` runner tạo cho từng job). Build template tự kiểm tra NAT và dừng nếu lỗi (không "continuing" như hello-world). Không đổi privileged/nesting/AppArmor/`RUNNERS_PER_CT`/labels.
- 2026-12-08: **2 runner/LXC + label VPN** — người dùng yêu cầu: mỗi LXC 2 runner; runner 1 `vn-gaqc-docker,vn-vpnqc-docker`, runner 2 `vn-gaqc-docker`; LXC có runner thì đúng 1 runner mang `vn-vpnqc-docker`. Chọn: label chung `RUNNER_LABELS` + label riêng `VPN_RUNNER_LABEL` cho runner số 1 (thay vì danh sách labels theo từng runner) → bất biến giữ đúng với mọi `RUNNERS_PER_CT ≥ 1`; không có công tắc tắt; từ chối cấu hình trùng ở cả `clone.sh` và đầu lượt `recycle.sh`. Bỏ `test-setup` khỏi file mẫu theo danh sách labels người dùng nêu. Không đổi `MAX_RUNNERS` (mẫu vẫn 30 LXC → 60 runner). ✅ Chẩn đoán 2026-12-03 (Asana task `1221118610057658`, đo từ GitHub API): 69–117 job đồng thời trên LXC chỉ từ 2 repo (screenshot + console) so với ≤ ~20 lúc khỏe, job screenshot bị hủy ở mốc timeout 30 phút → số LXC cần chọn lại; người dùng chưa chọn. Không so labels trong `FORCE_UPDATE` (xem mục 9).
