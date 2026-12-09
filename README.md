# Mornintor cho Windows (nhánh `win-scan`)

Phiên bản Windows của `mornintor` (app macOS): quét dung lượng ổ đĩa, so với lần quét trước và chỉ ra **chính xác thư mục nào** tăng hay giảm.
Khác bản macOS: **không phải phần mềm**. Không cài app, không lịch chạy, không web server. Mỗi lần chạy là tải `scan.ps1` từ link raw trên git rồi chạy luôn. Kết quả là **1 file HTML**.

Chỉ cần Windows PowerShell 5.1 (có sẵn trên Windows 10/11/Server) hoặc PowerShell 7.

## Chạy

Mở PowerShell (nên mở bằng quyền Administrator để đọc được nhiều thư mục hơn) và dán:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Open
```

- Phần đầu bật TLS 1.2 (cần cho Windows cũ, vô hại với Windows mới).
- Dùng dạng `& ([scriptblock]::Create(...))` thay vì `irm ... | iex` để truyền được tham số và không làm bẩn session.
- `-Open` mở file HTML bằng Chrome khi xong. Bỏ đi nếu chỉ cần đường dẫn file (được in ở dòng cuối).
- Muốn cố định phiên bản: thay `win-scan` trong link bằng mã commit.

## Lệnh hay dùng

Mở PowerShell bằng quyền Administrator rồi dán nguyên dòng. Khi dùng `-Clean`, đóng Chrome/Edge/Firefox và dừng job Selenium/Puppeteer trước.

**Quét và mở report:**
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Open
```

**Dọn rồi quét lại** (có hỏi `y/N` trước khi xoá; report phản ánh trạng thái sau khi dọn, có mục "Đã dọn"):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -Open
```

**Dọn không hỏi rồi quét lại**, gồm cả cache Selenium/Puppeteer (dùng cho nhiều máy; thêm `hibernate` vào danh sách để xoá cả `hiberfil.sys`):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -Yes -CleanItems temp,npm,chrome-model,firefox-cache,wu,devcache -Open
```

**Xem trước sẽ dọn được bao nhiêu** (không xoá, không quét):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -DryRun -NoScan -Open
```

**Chỉ dọn, không quét** (nhanh, không hỏi):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -Yes -NoScan
```

**Dọn một mục** (ví dụ chỉ cache npm, có hỏi `y/N`):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Clean -CleanItems npm -NoScan
```

**Quét cả ổ C:** (lâu hơn; hard link làm tổng có thể lớn hơn "đã dùng" thật):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Path C:\ -Open
```

**So với một ngày cụ thể** (cần khi quét hai lần trong cùng một ngày):
```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1))) -Vs 2026-12-08 -Open
```

Mặc định `-Clean` dọn: Temp (file cũ hơn 1 ngày), cache npm, model AI của Chrome, cache Firefox, cache Windows Update (cần Admin). Quét mà không có `-Clean` thì không xoá gì. Chi tiết từng mục ở phần *Dọn dẹp*.

GitHub cache link raw khoảng 5 phút sau mỗi lần push. Muốn có bản vừa push ngay hoặc chạy đồng loạt một phiên bản cố định, thay `win-scan` trong link bằng mã commit đầy đủ (lấy bằng `git rev-parse HEAD`).

Truyền tham số: thêm sau lệnh, ví dụ `... -Path D:\ -ShowMinMB 100 -Out C:\temp\disk.html`.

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
| `-DryRun` | Chỉ đo dung lượng sẽ giải phóng, không xoá gì (cùng `-Clean`) | tắt |
| `-Yes` | Không hỏi xác nhận (cùng `-Clean`) | tắt |
| `-NoScan` | Chỉ dọn, bỏ qua bước quét ổ đĩa (cùng `-Clean`) | tắt |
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
| `devcache` | `~\.cache\selenium` và `~\.cache\puppeteer` (lần chạy test sau phải tải lại vài GB) | không | không |
| `hibernate` | `powercfg /h off` (xoá `hiberfil.sys`, tắt luôn Fast Startup) | không | có |

```powershell
# xem trước, không xoá gì, không quét (nhanh)
... -Clean -DryRun -NoScan -Open

# dọn mặc định, có hỏi y/N, rồi quét và so sánh
... -Clean -Open

# chạy không tương tác trên nhiều máy: dọn mặc định + cả cache Selenium/Puppeteer, bỏ quét
... -Clean -Yes -NoScan -CleanItems temp,npm,chrome-model,firefox-cache,wu,devcache
```

(`...` là phần lệnh tải script ở mục *Chạy*; lệnh đầy đủ để dán nằm ở mục *Lệnh hay dùng*.)

Các lớp bảo vệ:
- Chỉ xoá đúng các đường dẫn trong bảng trên, tính từ biến môi trường của user đang chạy. Từ chối gốc ổ đĩa; từ chối `%TEMP%` nếu tên thư mục không có `tmp`/`temp`.
- Không đi theo symlink/junction: nếu gặp, chỉ gỡ chính liên kết, không đụng vào nơi nó trỏ tới.
- File đang được dùng thì bỏ qua và đếm vào ghi chú, không báo lỗi. Đóng trình duyệt và dừng job Selenium/Puppeteer trước thì xoá được nhiều hơn.
- Mặc định liệt kê dung lượng từng mục rồi hỏi `y/N`. Chạy không tương tác phải thêm `-Yes`, nếu không script dừng với thông báo rõ ràng.
- `node_modules` của project cũ **không** nằm trong danh sách, vì cần người chọn project nào còn dùng: `npx npkill -d $env:USERPROFILE\projects`.

## Dữ liệu và quyền riêng tư

- Script chỉ đọc kích thước thư mục. Không gửi dữ liệu đi đâu; kết nối mạng duy nhất là lúc tải `scan.ps1`.
- Snapshot (`data\<ngày>.tsv`, 1 file/ngày, giữ 90 ngày) và report nằm trong `-StateDir`. Chạy lại cùng ngày thì ghi đè snapshot của ngày đó và so với ngày trước (muốn so với một ngày cụ thể: `-Vs 2026-12-08`). Snapshot định dạng cũ (chỉ có thư mục >= 10 MB) vẫn đọc được; phần không có dữ liệu để so sánh hiện `—` thay vì số bịa ra.
- Máy tạm thời/ephemeral (vd. runner GitHub-hosted) mất `-StateDir` sau mỗi job nên luôn là "lần đầu". Trỏ `-StateDir` tới ổ cố định nếu muốn so sánh.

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

⚠️ **Chưa kiểm chứng trên Windows:** tab **Thay đổi** khi script tự so hai snapshot do chính nó ghi (mới thử bằng dữ liệu ghép tay), các mục `-Clean` ngoài `npm` (`temp`, `chrome-model`, `firefox-cache`, `wu`, `devcache`, `hibernate`), và mở report bằng `-Open`. Script được viết trên macOS không có PowerShell, nên lần đầu dùng `-Clean` trên máy mới hãy chạy `-Clean -DryRun -NoScan` để xem trước. Nếu có lỗi, dán nguyên thông báo lỗi để sửa.
