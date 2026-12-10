# Mornintor cho Windows (nhánh `win-scan`)

Phiên bản Windows của `mornintor` (app macOS): quét dung lượng ổ đĩa, so với lần quét trước và chỉ ra **chính xác thư mục nào** tăng hay giảm.
Khác bản macOS: **không phải phần mềm**. Không cài app, không lịch chạy, không web server. Mỗi lần chạy là tải `scan.ps1` từ link raw trên git rồi chạy luôn. Kết quả là **1 file HTML**.

Chỉ cần Windows PowerShell 5.1 (có sẵn trên Windows 10/11/Server) hoặc PowerShell 7.

**macOS:** có bản riêng `scan.sh` (cùng báo cáo, cùng so sánh snapshot, cùng kiểm kê axios), xem mục [Mornintor cho macOS](#mornintor-cho-macos-scansh) ở cuối file.

## Chạy

Mở PowerShell bằng quyền Administrator (để đọc được nhiều thư mục hơn), đóng Chrome/Edge/Firefox, ZAP, Screaming Frog và dừng job Selenium/Puppeteer, rồi dán một lệnh duy nhất. Nó dọn, quét, ghi report HTML, **upload report lên S3 Upload Tool** và mở bằng Chrome kèm **trang QR** của link:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -Yes -Upload -Open -CleanItems temp,npm,chrome-model,firefox-cache,wu,hibernate,devcache,build-cache,recycle-bin,browser-cache,windows-logs,google-updater,zap-sessions,screamingfrog,node-modules-axios,cullat-repos
```

- Lệnh có **`-Yes`**: script **xoá luôn không hỏi**, rồi in bảng đã giải phóng bao nhiêu. Muốn xem trước và được hỏi `y/N`, bỏ `-Yes`; muốn chỉ đo không xoá, thêm `-DryRun -NoScan`.
- Các mục dọn: Temp (file cũ hơn 1 ngày), cache npm, model AI của Chrome, cache Firefox, cache Windows Update, tắt Hibernate (xoá `hiberfil.sys`), cache Selenium/Puppeteer/Cypress/node-gyp, cache build Maven/NuGet/Gradle, thùng rác, cache Edge/Chrome/WebView (không đụng dữ liệu offline của site), log cũ của Windows/MongoDB/SQL Server, `crx_cache` của Google; và các mục dữ liệu: session ZAP, dữ liệu crawl Screaming Frog cũ hơn 30 ngày, `node_modules` có axios (chỉ máy không phải cullat), và **repo cũ trên máy cullat** (`cullat-repos`, chỉ máy hostname chứa cullat). Nhóm cache/log tạo lại được; **các mục dữ liệu thì xoá rồi không lấy lại được (hoặc phải cài lại)**, mà lệnh này xoá luôn không hỏi: nếu một máy còn cần session ZAP hay crawl Screaming Frog cũ, bỏ `zap-sessions` / `screamingfrog` khỏi `-CleanItems`; trên máy không phải cullat, project có axios sẽ mất `node_modules` và cần `npm install` lại, nên bỏ `node-modules-axios` nếu chưa muốn; trên máy cullat, 25 repo trong danh sách mất **cả thư mục** (xem bảng `cullat-repos`), nên bỏ `cullat-repos` nếu chưa muốn.
- `node-modules-axios` đã chạy thật trên 7 máy không phải cullat (243 bản axios xoá, khớp kiểm kê). `cullat-repos` **chưa chạy thật trên Windows**: nên chạy trước trên một máy cullat với `-DryRun -NoScan -CleanItems cullat-repos` để xem repo nào sẽ xoá, repo nào bị bỏ qua và vì sao.
- `node-modules-old` (xoá `node_modules` của project không hoạt động, theo tuổi) **cố ý không có trong lệnh**: chưa kiểm chứng trên Windows. Muốn thử, thêm `node-modules-old` vào `-CleanItems` và chạy trước với `-DryRun -NoScan` trên một máy để xem danh sách đường dẫn sẽ xoá; chỉ chạy thật sau khi danh sách đúng ý.
- Thứ tự: dọn trước, quét sau, nên report và snapshot phản ánh trạng thái sau khi dọn; report có mục **Đã dọn** và tự so với snapshot gần nhất trước hôm nay.
- Phần đầu bật TLS 1.2 (cần cho Windows cũ, vô hại với Windows mới). Dạng `& ([scriptblock]::Create(...))` cho phép truyền tham số và không làm bẩn session.
- Cùng lượt quét, script **kiểm kê axios** (phiên bản, bản bị cài mã độc 1.14.1/0.30.4, dấu vết RAT) và hiện ở tab **axios** của report. Nó quét thêm các ổ cố định khác (D:, E:, ...) chỉ để tìm axios; nếu ổ đó rất lớn, thêm `-NoOtherDrives` vào cuối lệnh. Chi tiết ở mục *Kiểm tra axios*.
- Sau khi upload xong, script in link và mở thêm một tab chứa **mã QR của link**: quét bằng điện thoại để xem report. Link được lưu cạnh report trong `qr-<ngày>_<giờ>.html`.
- Muốn đổi hành vi, thêm hoặc bớt tham số ở cuối lệnh theo bảng dưới (ví dụ bỏ `-Yes` để được hỏi `y/N` trước khi xoá, bỏ `-Upload` để không gửi gì ra ngoài, đổi mốc ngày của dữ liệu cũ bằng `-OlderThanDays 90`).
- GitHub cache link raw khoảng 5 phút sau mỗi lần push. Muốn cố định một phiên bản, thay `win-scan` trong link bằng mã commit đầy đủ.

| Tham số | Ý nghĩa | Mặc định |
|---|---|---|
| `-Path` | Thư mục/ổ cần quét (nhiều giá trị cách nhau dấu phẩy) | `C:\Users`, `ProgramData`, `Program Files` (+x86), `Windows\Temp`, `SoftwareDistribution`, `Installer`, `Logs`, `Panther`, mọi thư mục khác ở gốc ổ (vd. `C:\actions-runner`), `$Recycle.Bin` (khi chạy Admin), và `pagefile.sys`/`hiberfil.sys`/`swapfile.sys` |
| `-Out` | Đường dẫn file HTML | `%LOCALAPPDATA%\Mornintor\reports\<ngày>.html` (kèm `latest.html`) |
| `-Open` | Mở file HTML bằng Chrome sau khi quét (không thấy Chrome thì dùng trình duyệt mặc định) | tắt |
| `-Vs` | Ngày snapshot cũ để so sánh (`yyyy-MM-dd`) | snapshot ngay trước hôm nay |
| `-StateDir` | Nơi lưu snapshot + report | `%LOCALAPPDATA%\Mornintor` |
| `-NoSave` | Không lưu snapshot (HTML vẫn ghi) | tắt |
| `-Clean` | Dọn các thứ xoá được (xem mục *Dọn dẹp*) | tắt |
| `-CleanItems` | Mục cần dọn: `temp, npm, chrome-model, firefox-cache, wu, devcache, hibernate`, hoặc `all` | `temp, npm, chrome-model, firefox-cache, wu` |
| `-OlderThanDays` | Với `zap-sessions`, `screamingfrog`, `windows-logs`: chỉ xoá thứ không sửa trong từng đó ngày (từ 1 trở lên; `node-modules-old` dùng tối thiểu 90) | 30 |
| `-DryRun` | Chỉ đo dung lượng sẽ giải phóng, không xoá gì (cùng `-Clean`) | tắt |
| `-Yes` | Không hỏi xác nhận (cùng `-Clean`) | tắt |
| `-NoScan` | Chỉ dọn, bỏ qua bước quét ổ đĩa (cùng `-Clean`) | tắt |
| `-Upload` | Sau khi quét xong, upload file report HTML lên công cụ S3 Upload rồi tạo trang QR của link (xem *Dữ liệu và quyền riêng tư*) | tắt |
| `-UploadUrl` | Địa chỉ công cụ upload (`POST <địa chỉ>/api/upload`) | `https://s3-upload-tool.box.gravity.codes` |
| `-NoOtherDrives` | Không quét thêm các ổ cố định khác (D:, E:, ...) để tìm axios | tắt (có quét) |
| `-ShowMinMB` | Chỉ hiện thay đổi từ mức này trở lên | 50 |
| `-KeepMinMB` | Chỉ lưu thư mục từ mức này trở lên vào snapshot và report. Nhỏ hơn thì chi tiết hơn, file lớn hơn | 1 |
| `-FileMinMB` | Ghi lại từng file từ mức này trở lên (tối đa 3000 file lớn nhất) | 20 |
| `-Workers` | Số luồng quét song song | 8 |

## File HTML có gì

Một file tự chứa (CSS + JavaScript inline, không gọi gì ra ngoài, có dark mode), mở bằng bất kỳ trình duyệt hiện đại nào. Dữ liệu quét nằm trong file dưới dạng JSON, mọi thao tác lọc/sắp xếp chạy ngay trong trình duyệt.

**Thanh trên cùng**: ổ trống/đã dùng và mức thay đổi so với lần quét trước (đỏ = xấu), ngày quét, ô tìm kiếm (phím `/`).

| Tab | Nội dung |
|---|---|
| **Tổng quan** | Số liệu ổ đĩa; thanh phân bổ (mỗi vùng quét chiếm bao nhiêu, phần "không thấy"); điểm nóng dung lượng; cảnh báo; thư mục không đọc được; kết quả `-Clean` |
| **Cây thư mục** | Cây đầy đủ mọi thư mục từ `-KeepMinMB` trở lên **và file lớn**, mỗi dòng có: thanh % so với thư mục cha, dung lượng, thay đổi so với lần trước, số file, ngày sửa gần nhất, nhãn gợi ý (`xoá được` / `xem lại` / `giữ`), nhãn `mới` / `đã xoá`. Bấm tiêu đề cột để sắp xếp; mũi tên bàn phím để di chuyển/mở/đóng |
| **Thay đổi** | (khi có snapshot cũ) Điểm tăng/giảm cụ thể nhất, gồm cả file; phần tăng mà các vùng quét không giải thích được |
| **File lớn** | Mọi file từ `-FileMinMB`: dung lượng, thư mục, ngày sửa, thay đổi; sắp xếp theo cột; nút chép đường dẫn |
| **Loại file** | Dung lượng và số file theo đuôi (`.dll`, `.vhdx`, ...); bấm một đuôi để xem các file lớn đó |
| **Gợi ý dọn** | Gom theo loại (cache, temp, node_modules, Docker, ...) với tổng dung lượng và nút chép lệnh `Remove-Item` từng mục hoặc cả nhóm. Lệnh chỉ được **sao chép**, không bao giờ tự chạy |
| **axios** | Kiểm kê mọi `node_modules\axios` tìm thấy (phiên bản, project, bản lồng trong package khác), đánh dấu `cần nâng` / `đã vá` / **bị cài mã độc**, kèm kiểm tra dấu vết RAT. Có khung đỏ ở đầu tab Tổng quan nếu thấy dấu hiệu (xem *Kiểm tra axios*) |

Chọn một dòng trong cây để mở **panel chi tiết** bên phải: đường dẫn bấm được từng cấp, % ổ đĩa/% thư mục cha, số file, ngày sửa, thành phần lớn nhất, file lớn bên trong, phần dung lượng còn lại không liệt kê riêng, và nút sao chép đường dẫn/lệnh xoá.

**Tìm kiếm** (ô trên cùng, áp dụng cho Cây, File lớn, Thay đổi, Gợi ý dọn; các điều kiện cách nhau bằng dấu cách, phải thoả tất cả):

| Gõ | Nghĩa |
|---|---|
| `node_modules` | tên thư mục/file chứa chữ đó (từ khớp được tô vàng) |
| `selenium driver` | nhiều từ: các từ đầu nằm trong đường dẫn, từ cuối khớp tên |
| `!cache` | loại trừ tên chứa chữ đó |
| `>500mb` `<10mb` | dung lượng lớn hơn / nhỏ hơn (`kb`, `mb`, `gb`, `tb`) |
| `+100mb` `-100mb` | tăng / giảm từ 100 MB so với lần quét trước |
| `old:90d` `new:7d` | không sửa 90 ngày / có sửa trong 7 ngày (`d` ngày, `w` tuần, `m` tháng, `y` năm) |
| `ext:vhdx` | file có đuôi `.vhdx` |
| `re:\.(zip\|7z)$` | biểu thức chính quy trên đường dẫn đầy đủ |

Ví dụ: `>1gb old:180d` = thư mục/file trên 1 GB mà 6 tháng rồi không ai sửa. Thanh công cụ của cây còn có: lọc dung lượng tối thiểu, **Gộp chuỗi** (thư mục chỉ có một nhánh chiếm >= 90% gộp thành một dòng), bật/tắt file lớn, **Chỉ thay đổi**, và các nút mở 1 cấp / mở >= 1 GB / mở tất cả / thu gọn.

Lần quét đầu tiên chưa có gì để so sánh nên không có tab **Thay đổi** và cột thay đổi.

## Dọn dẹp (`-Clean`, tắt mặc định)

Xoá các thứ an toàn để xoá, rút ra từ kết quả quét thực tế. Chạy **trước** khi quét nên report và snapshot phản ánh trạng thái sau khi dọn, và report có thêm mục **Đã dọn**.

| Mục | Xoá gì | Mặc định | Cần Admin |
|---|---|---|---|
| `temp` | `%TEMP%`: chỉ file cũ hơn 1 ngày (thư mục `scoped_dir*` của Chrome/chromedriver, ...) | có | không |
| `npm` | cache npm (`%LOCALAPPDATA%\npm-cache\_cacache`) | có | không |
| `chrome-model` | model AI on-device của Chrome (`Chrome\User Data\OptGuideOnDeviceModel`) | có | không |
| `firefox-cache` | `cache2` trong mọi profile Firefox | có | không |
| `wu` | `C:\Windows\SoftwareDistribution\Download` (dừng rồi bật lại dịch vụ `wuauserv`, `bits`) | có | có |
| `devcache` | `~\.cache\selenium`, `~\.cache\puppeteer`, `Local\Cypress\Cache`, `Local\node-gyp\Cache` (lần chạy test/build sau phải tải lại vài GB) | không | không |
| `build-cache` | `~\.m2\repository`, `~\.nuget\packages`, `~\.gradle\caches`, `NuGet\v3-cache` (build lần sau phải tải lại từ mạng) | không, chỉ khi gọi tên | không |
| `recycle-bin` | `$Recycle.Bin` của mọi ổ cố định | không, chỉ khi gọi tên | có |
| `browser-cache` | `Cache`, `Code Cache`, `GPUCache`, `DawnCache`, `Service Worker\CacheStorage`, shader cache trong mọi profile Edge và Chrome (chỉ thư mục profile thật), và WebView2 của thành phần Windows và SortSite. Không đụng `Service Worker\CacheStorage` vì đó là dữ liệu offline của site (đóng trình duyệt trước) | không, chỉ khi gọi tên | không |
| `windows-logs` | `C:\Windows\Logs` (trừ `MeasuredBoot`), `Panther`, `WER`, `USOShared\Logs`, `EdgeUpdate\Log`, log của MongoDB và SQL Server Setup: chỉ file cũ hơn `-OlderThanDays` ngày | không, chỉ khi gọi tên | có |
| `google-updater` | `GoogleUpdater\crx_cache` trong `Program Files` và `Program Files (x86)` (tự tạo lại) | không, chỉ khi gọi tên | có |
| `hibernate` | `powercfg /h off` (xoá `hiberfil.sys`, tắt luôn Fast Startup) | không | có |
| `zap-sessions` | `~\ZAP\sessions` và `~\OWASP ZAP\sessions`: chỉ file không sửa trong `-OlderThanDays` ngày (mặc định 30). Session ZAP là kết quả quét bảo mật, nên xác nhận với chủ máy trước | không, chỉ khi gọi tên | không |
| `screamingfrog` | `~\.ScreamingFrogSEOSpider\ProjectInstanceData`: xoá **nguyên** thư mục của lần crawl nào có file mới nhất cũ hơn `-OlderThanDays` ngày (không xoá lẻ file). Đóng Screaming Frog trước | không, chỉ khi gọi tên | không |
| `node-modules-old` | `node_modules` của project trong thư mục user và các ổ cố định khác, chỉ khi **cả bốn điều** đúng: project có `package.json` **và lockfile** (để `npm ci` cài lại được); **không file nào** trong project (code, config, build, git) được sửa trong tối thiểu 90 ngày; không có tiến trình nào đang chạy với đường dẫn project; `node_modules` là thư mục thật (không phải junction/symlink). Xoá **trọn** thư mục. Bỏ qua thư mục `.` ẩn, `AppData`, `scoop`, `inetpub`, runner CI, app Electron (`resources\app`). Khi đo hoặc `-DryRun`, script **in từng đường dẫn và dung lượng** sẽ xoá | không, chỉ khi gọi tên | không |
| `node-modules-axios` | `node_modules` của project **có axios** (trực tiếp hoặc lồng một cấp), xoá **trọn** thư mục; **chỉ chạy trên máy hostname không chứa `cullat`** (kiểm tra `COMPUTERNAME`, `MachineName` và tên DNS; không đọc được tên thì cũng bỏ qua). Không cần lockfile hay tuổi project; vẫn giữ các chốt chặn: project phải có `package.json`, `node_modules` không phải junction, không trong app Electron, bỏ qua `AppData`, thư mục ẩn, `extensions`, thư mục runner CI (`actions-runner*`, `runner*`, có file `.runner`); chỉ quét thư mục user và ổ NTFS/ReFS khác. **Bỏ qua project đang có tiến trình chạy với đường dẫn project** (kiểm tra lại ngay trước khi xoá); không đọc được danh sách tiến trình (WMI) thì **không xoá gì**. Script **đọc phiên bản axios và kiểm tra `plain-crypto-js` TRƯỚC khi xoá** và đưa vào report/CSV (đánh dấu "đã xoá lúc dọn"), nên xoá `node_modules` không làm mất bằng chứng bản độc. In từng đường dẫn đã xoá ở console. Xoá xong project đó phải `npm install` lại mới chạy được | không, chỉ khi gọi tên | không |
| `cullat-repos` | **Chỉ chạy trên máy hostname chứa `cullat`** (không đọc được tên thì bỏ qua). Trong `%USERPROFILE%\projects`, xoá **cả thư mục** (source + `node_modules`) của 25 repo: `gravity-asana-clone-02-2022`, `gravity-banners-checker-10-2023`, `gravity-comapre-dom-09-2024`, `gravity-compare-mapping-screenshot-09-2024`, `gravity-crawl-confluence-03-2024`, `gravity-honda-calculator-10-2023`, 12 repo `gravity-jenkins-automation-*` (`check-ada-10-2023`, `check-console-04-2022`, `check-google-indexed-v2-10-2023`, `compare-headers-10-2023`, `frontend-checklist-v2-10-2023`, `functionalities-check-v2-10-2023`, `links-check-v2-10-2023`, `performance-check-v2-10-2023`, `redirect-check-v2-10-2023`, `screenshot-v2-10-2023`, `sitemap-check-urls-v2-10-2023`, `spell-check-v2-10-2023`), `gravity-maintain-tool-06-2024`, `gravity-master-report-03-2022`, `gravity-monitor-duty-02-2024`, `gravity-projects-creation-10-2023`, `gravity-wp-elementor-starter-11-2023`, `honda-3d-verify-07-2024`, `honda-redesign-events-verify-07-2024`. Riêng `gravity-cullat-10-2023` **chỉ xoá các thư mục `node_modules`** (gốc, `packages\lambda`, `packages\screenshot`, tìm tối đa 8 cấp), giữ source. **Chỉ xoá repo khi git an toàn:** có thư mục `.git` và ít nhất một remote, không có thay đổi hay file chưa commit (`git status --porcelain --ignored --untracked-files=normal`; repo không ignore `node_modules` sẽ hiện `?? node_modules/` và bị bỏ qua), không stash, không commit hay tag nào chưa có trên remote (`git log HEAD --branches --tags --not --remotes`, so với nhánh remote đã lấy về lần cuối, script không `fetch`), không submodule, không worktree, không repo git lồng trong thư mục bị `.gitignore`, `git rev-parse --show-toplevel` đúng là thư mục đó, và tìm thấy `git.exe`. Repo nào không đạt (hoặc git báo lỗi, vd. sai chủ sở hữu thư mục) thì **bỏ qua và ghi lý do** vào report. **Ngoại lệ, xoá cả khi có thay đổi/file chưa commit** (quyết định ngày 2026-12-09, vì 7 repo này bị bỏ qua trên mọi máy cullat): `gravity-jenkins-automation-check-ada-10-2023`, `-compare-headers-10-2023`, `-functionalities-check-v2-10-2023`, `-performance-check-v2-10-2023`, `-screenshot-v2-10-2023`, `-spell-check-v2-10-2023` và `gravity-monitor-duty-02-2024`; thay đổi chưa commit của chúng được ghi vào report trước khi xoá, còn stash, commit/tag chưa push và repo lồng vẫn chặn. Cũng bỏ qua repo đang có tiến trình chạy với đường dẫn repo; không đọc được danh sách tiến trình (WMI) thì dừng, không xoá gì thêm. **Mất kèm:** file bị `.gitignore` (vd. `.env`, thư mục output) mất cùng repo; script in tên chúng ở console và ghi vào report **sau khi** đã xoá, nên cần xem trước bằng `-DryRun`. Axios trong `node_modules` được ghi nhận vào report/CSV (đánh dấu "đã xoá lúc dọn") trước khi xoá | không, chỉ khi gọi tên | không |

`zap-sessions`, `screamingfrog`, `node-modules-old`, `node-modules-axios` và `cullat-repos` là **dữ liệu người dùng/project**, không phải cache: chúng chỉ chạy khi bạn gọi tên trong `-CleanItems` và **không** nằm trong `all`. Nên chạy với `-DryRun` hoặc không có `-Yes` để xem dung lượng và được hỏi trước. Ví dụ gọi tên: `-CleanItems temp,npm,hibernate,zap-sessions,screamingfrog`.

**Cố ý không có trong `-Clean`** (không tạo lại được hoặc là trạng thái đang chạy): file backup database (`.bak`, `.bacpac`), dữ liệu đầu ra của tool (vd. file CSV thu thập), file trong `Downloads`, và thư mục `_work` của runner CI. Xoá những thứ này bằng tay sau khi xác nhận với chủ dữ liệu.

Các lớp bảo vệ:
- Chỉ xoá đúng các đường dẫn trong bảng trên, tính từ biến môi trường của user đang chạy. Từ chối gốc ổ đĩa; từ chối `%TEMP%` nếu tên thư mục không có `tmp`/`temp`.
- Không đi theo symlink/junction: nếu gặp, chỉ gỡ chính liên kết, không đụng vào nơi nó trỏ tới.
- File đang được dùng thì bỏ qua và đếm vào ghi chú, không báo lỗi. Đóng trình duyệt và dừng job Selenium/Puppeteer trước thì xoá được nhiều hơn.
- Mặc định liệt kê dung lượng từng mục rồi hỏi `y/N`. Chạy không tương tác phải thêm `-Yes`, nếu không script dừng với thông báo rõ ràng.
- `node_modules` của project cũ **không** nằm trong danh sách, vì cần người chọn project nào còn dùng.

## Dữ liệu và quyền riêng tư

- Mặc định script chỉ đọc kích thước, ngày sửa và tên thư mục/file. Không gửi gì đi đâu; kết nối mạng duy nhất là lúc tải `scan.ps1`.
- **Chỉ khi có `-Upload`**, script gửi đúng một file: report HTML vừa tạo, tới `-UploadUrl` (mặc định `https://s3-upload-tool.box.gravity.codes`). File được lưu trên S3 ở `.../uploads/<mã ngẫu nhiên>/mornintor/<tên máy>/<ngày_giờ>.html` và **ai có link đều xem được, không cần đăng nhập**. Report chứa đường dẫn thư mục và tên file trên máy (tên user, tên project), nên đừng chia sẻ link ra ngoài. Snapshot không được upload.
- Mã QR được tạo ngay trên máy bằng JavaScript trong trang `qr-*.html`; link không gửi cho dịch vụ QR nào.
- Snapshot (`data\<ngày>.tsv`, 1 file/ngày, giữ 90 ngày) và report nằm trong `-StateDir`. Chạy lại cùng ngày thì ghi đè snapshot của ngày đó và so với ngày trước (muốn so với một ngày cụ thể: `-Vs 2026-12-08`). Snapshot định dạng cũ (chỉ có thư mục >= 10 MB) vẫn đọc được; phần không có dữ liệu để so sánh hiện `—` thay vì số bịa ra.
- Máy tạm thời/ephemeral (vd. runner GitHub-hosted) mất `-StateDir` sau mỗi job nên luôn là "lần đầu". Trỏ `-StateDir` tới ổ cố định nếu muốn so sánh.

## Kiểm tra axios

Trong lúc quét, script nhặt luôn `package.json` của mọi `node_modules\axios` và mọi thư mục `node_modules\plain-crypto-js` (gần như không tốn thêm thời gian), rồi gom vào tab **axios** của report. Console in một dòng tóm tắt: `axios: N bản, cần nâng X, bị cài mã độc Y, dấu vết RAT Z`.

- **Tên máy và đường dẫn tới axios:** tiêu đề report có tên máy; tab **axios** liệt kê từng bản với phiên bản, trạng thái và **đường dẫn đầy đủ tới thư mục axios**, kèm nút **Tải CSV** (cột: máy, phiên bản, trạng thái, đường dẫn, trực tiếp/lồng). Script cũng ghi sẵn file `axios-<tên máy>-<ngày>.csv` cạnh report (`%LOCALAPPDATA%\Mornintor\reports`) và in đường dẫn file đó ở console, nên gom danh sách của nhiều máy chỉ cần lấy các file CSV này.
- **Bản bị cài mã độc:** `axios@1.14.1` và `axios@0.30.4` (công bố ngày 31/03/2026, bị npm gỡ sau khoảng 3 giờ), kèm package `plain-crypto-js`. Thấy bất kỳ cái nào, hay thấy dấu vết dưới đây, thì **xử lý như máy đã bị xâm nhập**: cô lập máy, xoá `node_modules\plain-crypto-js`, đổi toàn bộ token và mật khẩu từng dùng trên máy.
- **Dấu vết RAT** (chỉ đọc, theo Datadog Security Labs): `%PROGRAMDATA%\wt.exe`, `%PROGRAMDATA%\system.bat`, `%TEMP%\6202033.*`, khoá Run `MicrosoftUpdate` của các user đang đăng nhập, và `sfrclak` trong DNS cache.
- **Cần nâng:** bản thấp hơn mức đã vá các advisory công bố đến 28/11/2026 (1.21.0 cho nhánh 1.x, 0.35.0 cho nhánh 0.x). Bản đích khi nâng là bản mới nhất lúc viết (1.22.0 / 0.36.0). Các hằng số này nằm đầu `scan.ps1` (`$AxiosBad`, `$AxiosLatest`, `$AxiosMinSafe`); cập nhật khi có bản mới.
- **Phạm vi:** vùng quét mặc định **cộng các ổ cố định khác** (D:, E:, ...), chỉ để tìm package, không tính vào báo cáo dung lượng. Bỏ bằng `-NoOtherDrives` nếu ổ đó rất lớn. Không bao phủ lockfile, bản cài global, Docker image, CI, và máy macOS/Linux.
- **Giới hạn quan trọng:** không thấy gì chỉ nghĩa là *không thấy dấu vết lúc quét*. Mã độc tự xoá một phần dấu vết và bản độc đã bị npm gỡ, nên kết quả không chứng minh máy chưa từng cài.

## Cách quét và giới hạn

- Bộ quét viết bằng C# (biên dịch bằng `Add-Type` lúc chạy), quét song song, đi qua được đường dẫn dài > 260 ký tự (`node_modules`). Mỗi thư mục ghi lại dung lượng, số file và thời điểm sửa gần nhất của file trong đó; mỗi file lớn ghi lại dung lượng và ngày sửa; mọi file được cộng dồn theo đuôi.
- Kích thước là **kích thước logic của file** (`Length`), không phải dung lượng cấp phát trên đĩa. Hard link (vd. `WinSxS`) bị tính nhiều lần, vì vậy mặc định không quét `C:\Windows`. Muốn quét cả ổ: `-Path C:\` (lâu hơn, tổng có thể lớn hơn "đã dùng" thật vì hard link).
- Vùng quét nằm trong vùng quét khác (hoặc trùng) tự bị bỏ để file không bị đếm đôi.
- Có hơn 3000 file lớn thì chỉ giữ các file lớn nhất và ghi ngưỡng thực tế vào snapshot, để so sánh không báo nhầm file "mới"/"đã xoá".
- So sánh bỏ qua vùng không có trong snapshot cũ (vd. vùng quét mới thêm), không tính là "tăng".
- `-Clean` mục `npm` chỉ dọn `npm-cache\_cacache`, không đụng thư mục `_npx`.
- Không đi vào symlink/junction (như `du -x`). File OneDrive chưa tải về máy (cloud-only) bị bỏ qua vì không chiếm dung lượng.
- Thư mục không đọc được (không có quyền) được liệt kê trong report; dung lượng của chúng rơi vào phần "không thấy".
- Máy bật Constrained Language Mode/AppLocker hoặc EDR chặn `Add-Type` sẽ không chạy được (script báo lỗi rõ ràng).
- Không có Full Disk Access/TCC như macOS nên không có phần phân loại "cần cấp quyền".

## Trạng thái kiểm chứng

✅ **Đã chạy thật trên Windows (2026-12-08):**
- Bộ quét C# mới biên dịch và chạy được; quét 145.403 thư mục, 681.379 file trong **50 giây** (bản trước mất 545 giây, chưa tách được phần do bộ quét mới và phần do ổ đã được dọn).
- Ghi snapshot định dạng 2, dựng JSON, report mở trong Chrome không lỗi JS; JSON do PowerShell sinh ra đúng hợp đồng dữ liệu với phần JavaScript.
- `-Clean -DryRun -NoScan` đo đúng dung lượng; `-Clean -CleanItems npm` xoá thật cache npm (3,8 GB).

✅ **Giao diện report** (JavaScript) còn được thử trong Chrome trên dữ liệu thật và dữ liệu giả lập ~15.000 thư mục: mở/đóng/sắp xếp/lọc/tìm kiếm/bàn phím/chuyển tab/màn hình hẹp, tên file có ký tự đặc biệt, đường dẫn UNC, snapshot cũ; mở hoặc đóng tất cả khoảng 5 ms. Mã C# và PowerShell cũng được một lượt review độc lập, không thấy lỗi biên dịch.

✅ **Upload và QR (kiểm chứng ở phía macOS):** công cụ upload nhận đúng body multipart kiểu .NET `HttpClient` (đã gửi thử bằng byte y hệt, file 8 MB vẫn nhận); trang QR chạy trong Chrome và **ảnh chụp trang được quét ra đúng URL** bằng bộ giải mã QR của macOS (85/85 mã thử, phiên bản 1-13, đủ 8 mặt nạ).

✅ **axios:** tab axios được thử trong Chrome với dữ liệu kiểm kê thật (60 vị trí, 471 bản trên 17 máy) và ca giả lập có bản độc + dấu vết RAT (khung đỏ, cảnh báo ở Tổng quan); thuật toán đọc phiên bản (khoá `"version"` đầu tiên) được thử đúng trên `package.json` thật của 6 bản axios tải từ npm.

✅ **Đã chạy thật trên Windows (2026-12-09, máy `CULLAT-258`):** quét axios với phần C# mới nhặt **đúng 30 bản axios, trùng khớp từng phiên bản** với công cụ kiểm kê bên ngoài (file xlsx) cho cùng máy; quét thêm ổ `D:\` chạy được (không có axios ở đó, đúng với kiểm kê); `Test-AxiosIoc` chạy không lỗi và không thấy dấu vết RAT; `-Upload` + trang QR chạy trọn (link mở đúng report); `-CleanItems` gồm `temp`, `firefox-cache`, `hibernate` xoá thật (giải phóng 6,6 GB, trong đó Hibernate 6,4 GB), `zap-sessions` và `screamingfrog` chạy không lỗi trên máy không có dữ liệu cần dọn.

✅ **`node-modules-axios` đã xoá thật trên 7 máy không phải cullat (2026-12-09):** `MAINTAIN`, `WHISKY`, `STRONGBOW`, `HENIKEN`, `SORTSITE`, `TIGER`, `HONDA` xoá tổng cộng 243 bản axios (đúng số kiểm kê trước đó), report giữ đủ phiên bản và đường dẫn đã xoá, không máy nào báo lỗi; máy cullat bỏ qua đúng như thiết kế.

✅ **`cullat-repos` đã chạy thật trên 10 máy cullat (2026-12-09):** 8 máy xoá 18 repo và 3 thư mục `node_modules` của `gravity-cullat-10-2023`, bỏ qua 7 repo có thay đổi chưa commit; `CULLAT-259` xoá 9 repo và bỏ qua 16 (9 repo đã nâng axios chưa commit); không lỗi, không xoá dở. Phần xoá cưỡng bức 7 repo (`$CullatForceRepos`) mới thêm sau đó và **chưa chạy thật**; nên chạy trước với `-DryRun -NoScan -CleanItems cullat-repos` để xem danh sách thay đổi chưa commit sẽ mất.

⚠️ **Chưa kiểm chứng trên Windows:** tab **Thay đổi** khi script tự so hai snapshot do chính nó ghi (mới thử bằng dữ liệu ghép tay), việc xoá thật của `zap-sessions` và `screamingfrog` (mới chạy khi không có gì để xoá), các mục `-Clean` còn lại (`chrome-model`, `wu`, `devcache`), nhánh phát hiện bản axios bị cài mã độc (mới thử bằng dữ liệu giả lập, chưa có máy nào có bản độc thật), và mở report bằng `-Open` khi không có Chrome. Script được viết trên macOS không có PowerShell, nên lần đầu dùng `-Clean` trên máy mới hãy thêm `-DryRun -NoScan` để chỉ xem trước. Nếu có lỗi, dán nguyên thông báo lỗi để sửa.

# Mornintor cho macOS (`scan.sh`)

Cùng công cụ, viết lại cho macOS: quét dung lượng, so với lần quét trước, ghi **1 file HTML** (cùng giao diện: cây thư mục, file lớn, loại file, gợi ý dọn, thay đổi, axios), tuỳ chọn upload + trang QR. Không cài gì, không cần `sudo`. Cần bash (bản 3.2 có sẵn trên macOS là đủ) và `perl` có sẵn của macOS; bộ quét chạy song song nhiều tiến trình perl.

## Chạy (macOS)

Đóng Chrome, Firefox và Xcode (nếu mở), mở Terminal rồi dán một lệnh duy nhất, **không cần thêm cờ nào**. Mặc định nó dọn các mục mặc định (**xoá luôn, không hỏi**), quét, ghi report HTML, **upload report lên S3 Upload Tool**, **in mã QR của link ngay trên terminal** (quét bằng điện thoại, khỏi chờ trình duyệt) và mở bằng Chrome kèm **trang QR** của link:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.sh)
```

- Lệnh tải `scan.sh` từ link raw nên **repo phải để public**. Nếu repo chuyển private, link raw trả 404; khi đó dùng GitHub API với token chỉ đọc: `export GH_TOKEN=<fine-grained token, quyền Contents: Read trên repo này>` rồi thay phần `curl ...` bằng `curl -fsSL -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw" "https://api.github.com/repos/ynguyengravity/setup-github-runner/contents/scan.sh?ref=win-scan"`, hoặc `gh api -H "Accept: application/vnd.github.raw" "repos/ynguyengravity/setup-github-runner/contents/scan.sh?ref=win-scan"` trên máy đã đăng nhập `gh`.
- **Mặc định là dọn + xoá luôn không hỏi + upload + mở report.** Script in một dòng nói rõ các bước ở đầu lần chạy. Các mục dọn mặc định: cache npm, cache Firefox, cache tải về của Homebrew, model AI của Chrome, và mục con của `$TMPDIR`/`/tmp` mà cả cây không được sửa từ 3 ngày (xem *Dọn dẹp trên macOS*); chỉ là cache/temp, không đụng dữ liệu cá nhân hay project. Sau khi dọn, script in bảng đã giải phóng bao nhiêu.
- **Tắt bớt:** `--no-clean` (chỉ quét, không xoá gì), `--no-upload` (không gửi gì ra ngoài), `--no-open` (không mở trình duyệt); `--ask` để được hỏi `y/N` trước khi xoá; `--dry-run` (kèm `--no-scan` nếu muốn bỏ quét) chỉ đo dung lượng sẽ giải phóng, không xoá và mặc định không upload/mở. Dọn thêm (cache Selenium/Gradle/Xcode/trình duyệt, log, thùng rác): thêm `--clean-items` (xem bảng dưới). Các cờ cũ `--clean --yes --upload --open` vẫn dùng được nhưng đã là mặc định.
- **Upload là mặc định:** report chứa đường dẫn thư mục và tên file trên máy và ai có link đều xem được. Máy nào không muốn gửi gì ra ngoài thì thêm `--no-upload`.
- **Mã QR trên terminal:** upload xong, script in luôn mã QR của link ngay dưới dòng "Report đã upload" (chữ đen trên nền trắng cố định nên quét được cả khi terminal nền tối; mã được tạo ngay trên máy, link không gửi cho dịch vụ QR nào). Với link thường gặp, mã rộng 57 cột và cao 27 dòng: cửa sổ hẹp hơn thì script bỏ qua và báo cần bao nhiêu cột, thấp hơn thì vẫn in và nhắc phóng to cửa sổ. Không in khi đầu ra không phải terminal (chuyển hướng vào file, pipe). Trang `qr-*.html` vẫn được tạo và mở như trước.
- Dạng `bash <(...)` giữ nguyên bàn phím cho script (cần khi dùng `--ask`). Đừng dùng `curl ... | bash` với `--ask`.
- Lần đầu macOS có thể hiện hộp thoại "Terminal muốn truy cập Desktop / Documents / Downloads ...": bấm **Cho phép**. Muốn đọc được nhiều hơn và không bị hỏi, cấp **Full Disk Access** cho Terminal (System Settings > Privacy & Security > Full Disk Access) rồi chạy lại. Thư mục bị chặn được liệt kê trong report ("không đọc được"). Chạy tự động mà không ai bấm hộp thoại thì lần quét có thể bị treo chờ.
- Mục nào cần quyền mà Terminal chưa có (vd. model AI của Chrome khi chưa cấp Full Disk Access) được bỏ qua và ghi rõ "không đọc được" trong bảng đã dọn, không làm hỏng lần chạy.
- Report mặc định ở `~/Library/Application Support/Mornintor/reports/<ngày>.html` (kèm `latest.html`), snapshot ở `.../data/<ngày>.tsv` (1 file/ngày, giữ 90 ngày). Lần sau tự so với snapshot gần nhất trước hôm nay.
- GitHub cache link raw khoảng 5 phút sau mỗi lần push. Muốn cố định một phiên bản, thay `win-scan` trong link bằng mã commit đầy đủ.

| Tham số | Ý nghĩa | Mặc định |
|---|---|---|
| `--path DIR` | Thư mục cần quét (dùng nhiều lần được) | `/Users`, `/Applications`, `/Library`, `/System/Library/AssetsV2` (runtime Simulator iOS, model Apple Intelligence: thường chục GB), `/opt`, `/usr/local`, `/private/var/log`, `/private/var/folders`, `/private/tmp`, `/private/var/tmp`, `/cores`, và các thư mục tự tạo ở gốc ổ (vd. `/actions-runner`) |
| `--out FILE` | Đường dẫn file HTML | `<state-dir>/reports/<ngày>.html` |
| `--open` / `--no-open` | Mở report bằng Chrome (không có Chrome thì trình duyệt mặc định) | mở |
| `--vs YYYY-MM-DD` | Ngày snapshot cũ để so sánh | snapshot ngay trước hôm nay |
| `--state-dir DIR` | Nơi lưu snapshot + report | `~/Library/Application Support/Mornintor` |
| `--no-save` | Không lưu snapshot (HTML vẫn ghi) | tắt |
| `--clean` / `--no-clean` | Dọn các thứ xoá được trước khi quét (xoá luôn không hỏi). `--no-clean` = chỉ quét | dọn |
| `--clean-items LIST` | Mục cần dọn, cách nhau dấu phẩy, hoặc `all` | `temp,npm,chrome-model,firefox-cache,homebrew-cache` |
| `--older-than-days N` | Với `user-caches`, `user-logs`: chỉ xoá file không sửa từ N ngày | 30 |
| `--dry-run` | Chỉ đo, không xoá; kèm theo thì mặc định không upload/mở | tắt |
| `--ask` | Liệt kê từng mục rồi hỏi `y/N` trước khi xoá (cần terminal). `--yes` = không hỏi, đã là mặc định | không hỏi |
| `--no-scan` | Chỉ dọn, bỏ qua bước quét | tắt |
| `--upload` / `--no-upload` | Upload report lên S3 Upload Tool rồi in mã QR trên terminal và tạo trang QR (xem *Dữ liệu và quyền riêng tư*) | upload |
| `--upload-url URL` | Địa chỉ công cụ upload (`POST <địa chỉ>/api/upload`) | `https://s3-upload-tool.box.gravity.codes` |
| `--show-min-mb N` / `--keep-min-mb N` / `--file-min-mb N` | Ngưỡng hiện thay đổi / lưu thư mục / ghi từng file lớn (MB) | 50 / 1 / 20 |
| `--workers N` | Số tiến trình quét song song | số lõi CPU (4 đến 8) |

## Dọn dẹp trên macOS (`--clean`)

Chỉ xoá **bên trong thư mục của chính bạn** (`~`, `$TMPDIR`, `/tmp`), giữ lại thư mục gốc, không chạy bằng root. Mỗi thư mục đích được giải symlink ở **mọi cấp** và phải khớp đúng đường dẫn dự kiến (symlink ở bất kỳ cấp nào thì bỏ qua); việc xoá **không đi qua ổ/mount point khác** (`find -xdev`); đường dẫn có ký tự điều khiển (vd. xuống dòng) bị bỏ. Mục nào cũng là cache/log/temp tự tạo lại; không có mục xoá dữ liệu cá nhân hay project. Với `temp` và `user-caches` script **không xoá lẻ file trong một cây đang dùng**: chỉ xoá cả mục con trực tiếp khi *toàn bộ cây* của nó thuộc về bạn và không file nào được sửa trong N ngày (đọc/dùng không tính là sửa, nên cache lâu không ghi có thể bị coi là cũ và app phải tải lại).

| Mục | Xoá gì | Mặc định |
|---|---|---|
| `temp` | Mục con của `$TMPDIR` và `/tmp` mà cả cây không được sửa từ 3 ngày (giữ lại dấu vết RAT axios làm bằng chứng) | có |
| `npm` | `~/.npm/_cacache`, `~/.npm/_logs` | có |
| `chrome-model` | Model AI on-device của Chrome (`OptGuideOnDeviceModel`) | có |
| `firefox-cache` | `~/Library/Caches/Firefox` | có |
| `homebrew-cache` | `~/Library/Caches/Homebrew` (bản tải về) | có |
| `devcache` | Cache Selenium, Puppeteer, Playwright, Cypress, node-gyp | gọi tên |
| `build-cache` | Cache Gradle, NuGet, Cargo, CocoaPods, SwiftPM, Go, pip, Yarn. **Không gồm Maven** (`~/.m2/repository` chứa artifact `mvn install` không tải lại được) | gọi tên |
| `xcode-cache` | `DerivedData`, `* DeviceSupport`, `CoreSimulator/Caches` | gọi tên |
| `browser-cache` | Cache Chrome/Edge/Brave/Opera (`Cache`, `Code Cache`, `GPUCache`, ...) | gọi tên |
| `user-caches` | Mục con của `~/Library/Caches` mà cả cây không được sửa từ `--older-than-days` ngày | gọi tên |
| `user-logs` | File trong `~/Library/Logs` (kể cả báo cáo crash) không được sửa từ `--older-than-days` ngày | gọi tên |
| `trash` | `~/.Trash` (Terminal cần Full Disk Access, nếu không báo "không đọc được") | gọi tên |

Mặc định xoá luôn không hỏi (`--ask` để liệt kê rồi hỏi `y/N`, `--no-clean` để không xoá). Dọn trước, quét sau, nên report và snapshot phản ánh trạng thái sau khi dọn và có mục **Đã dọn**. Không có mục cần `sudo` (vd. `/Library/Caches`, `/private/var/log`): các mục đó chỉ xuất hiện trong tab **Gợi ý dọn** để bạn tự xử lý. Bản macOS **không** có các mục dành riêng cho máy Windows của Gravity (`node-modules-axios`, `cullat-repos`, `zap-sessions`, `screamingfrog`, `node-modules-old`).

## Kiểm tra axios trên macOS

Giống bản Windows: nhặt `package.json` của mọi `node_modules/axios` và mọi thư mục `node_modules/plain-crypto-js` ngay trong lượt quét, hiện ở tab **axios** và ghi `axios-<tên máy>-<ngày>.csv` cạnh report. Vùng tìm là vùng quét (mặc định gồm `/Users`, tức mọi project trong home). Các hằng số phiên bản (`AXIOS_BAD`, `AXIOS_LATEST`, `AXIOS_MINSAFE`) nằm trong đoạn perl nhúng trong `scan.sh`, giá trị giống `scan.ps1`; cập nhật cả hai khi có bản mới.

**Dấu vết RAT** (chỉ đọc, theo Datadog Security Labs và Elastic Security Labs về đợt tấn công 31/03/2026), trên macOS:
- `/Library/Caches/com.apple.act.mond` (binary giả daemon của Apple, Mach-O universal) và tiến trình chạy từ đường dẫn đó;
- `$TMPDIR/6202033*` hoặc `/tmp/6202033*` (dropper AppleScript, tự xoá);
- `/tmp/.<6 ký tự>.scpt` (AppleScript ẩn do RAT tạo; chỉ là dấu hiệu **nghi vấn**);
- kết nối đang mở tới máy chủ C2 `142.11.206.73` (`lsof -i`, chỉ thấy tiến trình của chính bạn).

Các nguồn không nêu cơ chế duy trì (LaunchAgent/LaunchDaemon) trên macOS nên script không tìm. Như bản Windows: không thấy gì chỉ nghĩa là *không thấy dấu vết lúc quét*; mã độc tự xoá một phần dấu vết.

## Cách quét và khác biệt so với Windows

- Bộ quét là perl nhúng trong `scan.sh`, **chia việc theo thư mục ở độ sâu 3 rồi chia cho `--workers` tiến trình** (`fork`), mỗi tiến trình ghi kết quả ra file tạm và tiến trình cha gộp lại.
- Kích thước là **dung lượng thực chiếm trên ổ** (`st_blocks`, như `du`), không phải kích thước logic: file sparse (vd. `Docker.raw`) và file nén APFS được tính theo phần đã cấp phát. File iCloud/OneDrive chưa tải về (dataless) thường có phần cấp phát bằng 0 nên không bị tính, nhưng điều này **chưa thử** vì máy dev không có iCloud/OneDrive. Hard link chỉ tính một lần trên toàn bộ các tiến trình quét (mỗi inode được "đánh dấu" bằng một file rỗng trong thư mục tạm). Đã đối chiếu với `du -sk` trên các thư mục thật: khớp từng KB.
- Không đi qua ổ/volume khác (như `du -x`) và không theo symlink. Ổ ngoài trong `/Volumes` không được quét.
- Ổ chứa dữ liệu là `/System/Volumes/Data`; "đã dùng" = tổng − trống của cả container APFS, nên phần "không thấy trong vùng quét" gồm cả macOS (volume System), swap/VM, snapshot Time Machine cục bộ và thư mục không đọc được. Dung lượng "purgeable" mà Finder tính là trống thì `df` không tính.
- Thư mục bị macOS chặn (TCC/SIP) hoặc của người dùng khác được liệt kê trong report; dung lượng của chúng rơi vào phần "không thấy". Phần "không thấy" còn gồm các volume System/Preboot/Recovery/VM (khoảng 25-40 GB), snapshot Time Machine cục bộ và `/System` (volume chỉ đọc).
- Nếu một tiến trình quét bị chết giữa chừng (hết RAM, bị dừng), report hiện khung đỏ **"Lần quét này CHƯA TRỌN VẸN"** (cả ở tab axios), console cảnh báo và **snapshot không được lưu** để lần sau không so sánh nhầm. Chạy lại.
- Tab **Gợi ý dọn** dùng bảng quy tắc riêng cho macOS (Xcode, Simulator, Homebrew, Docker, backup iPhone, bộ cài macOS, cache trình duyệt, ...). Lệnh xoá chép ra là `rm -rf -- '<đường dẫn>'`, chỉ được sao chép chứ không tự chạy.
- Tên file có ký tự đặc biệt (dấu nháy, `<script>`, xuống dòng) được thoát đúng trong report; file có xuống dòng trong tên vẫn được cộng vào tổng nhưng không được liệt kê riêng. Chuỗi phiên bản axios lạ (không phải dạng `1.2.3`, vd. chứa `=`, xuống dòng) bị bỏ thay vì đưa vào report/CSV.

## Trạng thái kiểm chứng (macOS)

✅ **Đã chạy thật trên macOS (2026-12-09, máy dev, bash 3.2.57, perl 5.34):** quét mặc định 289.393 thư mục, 1.574.657 file trong **20 giây**; kích thước các thư mục lớn **khớp `du -sk` từng KB**; hard link tính một lần, symlink bỏ qua; so sánh hai snapshot (file tăng, file mới, thư mục đã xoá) đúng số học; tab axios nhặt đúng phiên bản và đánh dấu `1.14.1` / `plain-crypto-js` là bị cài mã độc; dấu vết RAT giả lập (`6202033`, `.xxxxxx.scpt`) được phát hiện; tên file hiểm hóc (dấu nháy, `\`, `<script>`, tiếng Việt/Nhật/emoji, dấu cách, tên dài) không làm hỏng JSON hay giao diện.

✅ **Dọn dẹp** thử trên một `$HOME` giả: xoá đúng nội dung, giữ thư mục gốc, **không động tới thư mục nằm ngoài qua symlink**, giữ file mới (chỉ xoá file cũ ở `user-caches`/`user-logs`), dry-run không xoá gì, `$HOME` có dấu cách và dấu nháy đơn vẫn đúng, hỏi `y/N` qua terminal (trả lời `n` thì huỷ, `y` thì dọn), chạy không tương tác thiếu `--yes` thì dừng với thông báo rõ ràng.

✅ **Upload và QR:** thử với máy chủ giả trên localhost (đúng đường dẫn `/api/upload`, trường `file_0` là file report và `path_0`), trang QR mở trong Chrome và **ảnh chụp được giải mã ra đúng URL** bằng bộ giải mã QR của macOS. Giao diện report được thử trong Chrome headless, không có lỗi JS.

✅ **Chạy thật trên một máy Mac khác (2026-12-09, máy QC `C07HQ0YCQ6NY`, Apple silicon, có JAMF/Huntress):** quét mặc định 489.991 thư mục, 747.185 file trong 114 giây, không lỗi; `--upload` lên S3 Upload Tool **thật** chạy trọn, trang QR quét ra đúng link và report tải về mở được; 15 bản axios nhặt đúng (không bản độc, không dấu vết RAT). Lần chạy này phát hiện **vùng quét mặc định thiếu `/System/Library/AssetsV2`** (đã bổ sung, xem trên).

✅ **Review độc lập** (một agent đọc toàn bộ script và chạy các ca thử trên `$HOME` giả) tìm ra và đã sửa: `temp`/`user-caches` từng xoá lẻ file trong cây đang dùng, dọn dẹp đi qua mount point, symlink ở cấp giữa thoát được ra ngoài `$HOME`, tên thư mục có xuống dòng, tên mục dọn sai không dừng script, hard link bị tính nhiều lần giữa các tiến trình, quét lỗi nhưng report trông như đầy đủ, `HOME=//`, Maven trong `build-cache`, vài gợi ý "xoá được" quá rộng trong tab Gợi ý dọn. Mỗi ca đã được chạy lại để xác nhận.

✅ **Mã QR in trên terminal:** bộ mã hoá perl cho ra **đúng từng module** như bộ mã hoá JS của trang QR ở 13 độ dài chuỗi (phiên bản 1 đến 32, đủ vùng căn chỉnh và thông tin phiên bản); ảnh dựng lại từ đúng đầu ra terminal của link thật được bộ giải mã QR của macOS đọc ra **đúng URL**, kể cả link có tên máy dài hơn. Chạy trọn `scan.sh` trong pty với máy chủ upload giả ở các cửa sổ 100x40, 50x40 (quá hẹp: bỏ qua và báo), 100x24 (thấp: in kèm ghi chú), 57x31; không in khi đầu ra là pipe hay khi `--no-upload`. **Chưa thử** nhìn bằng mắt trong Terminal.app/iTerm thật và quét bằng camera điện thoại từ màn hình (một số font có thể hở khe giữa các dòng nửa khối; khi đó dùng trang QR).

⚠️ **Chưa kiểm chứng:** Mac Intel và macOS cũ hơn; máy đã cấp Full Disk Access (máy QC ở trên có 128 thư mục trong `~/Library` bị chặn, nhiều khả năng do chưa cấp); các hộp thoại TCC lần đầu; `--clean` chạy thật trên `$HOME` thật (mới thử trên `$HOME` giả); mục `trash` khi thiếu Full Disk Access; `--open` thật (chỉ thử với lệnh `open` giả); chạy qua `curl | bash`. Vì mặc định là xoá luôn, lần đầu trên máy mới hãy chạy trước `--dry-run --no-scan` để xem trước.
