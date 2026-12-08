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

Truyền tham số: thêm sau lệnh, ví dụ `... -Path D:\ -ShowMinMB 100 -Out C:\temp\disk.html`.

| Tham số | Ý nghĩa | Mặc định |
|---|---|---|
| `-Path` | Thư mục/ổ cần quét (nhiều giá trị cách nhau dấu phẩy) | `C:\Users`, `ProgramData`, `Program Files` (+x86), `Windows\Temp`, `Windows\SoftwareDistribution`, và `pagefile.sys`/`hiberfil.sys`/`swapfile.sys` |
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
| `-KeepMinMB` | Chỉ lưu thư mục từ mức này trở lên vào snapshot | 10 |
| `-Workers` | Số luồng quét song song | 8 |

## File HTML có gì

Một file tự chứa (CSS inline, không gọi gì ra ngoài, có dark mode):

- **Tổng quan**: dung lượng trống/đã dùng của ổ và mức thay đổi so với lần quét trước; cảnh báo nếu trống < 30 GB hoặc mất > 5 GB.
- **Thay đổi theo vùng**: cây từ vùng lớn tới thư mục con cụ thể, bấm để mở/đóng nhánh. Chỉ hiện thay đổi ≥ ngưỡng; chuỗi thư mục chỉ có một nhánh gây ra thay đổi được gộp thành một dòng.
- **Phần không thấy trong các vùng quét**: dung lượng đã mất mà các thư mục được quét không giải thích được (restore point, thư mục không đọc được, ổ khác).
- **Điểm tăng cụ thể nhất** / **Đã giảm**: các thư mục sâu nhất kèm gợi ý dọn (Docker/WSL, node_modules, cache npm/NuGet, Windows Update, Temp, OneDrive, ...).
- **Thư mục lớn nhất hiện tại** (≥ 1 GB).

Lần quét đầu tiên chưa có gì để so sánh, chỉ có tổng quan và thư mục lớn nhất.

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

(`...` là phần lệnh tải script ở mục *Chạy*.)

Các lớp bảo vệ:
- Chỉ xoá đúng các đường dẫn trong bảng trên, tính từ biến môi trường của user đang chạy. Từ chối gốc ổ đĩa; từ chối `%TEMP%` nếu tên thư mục không có `tmp`/`temp`.
- Không đi theo symlink/junction: nếu gặp, chỉ gỡ chính liên kết, không đụng vào nơi nó trỏ tới.
- File đang được dùng thì bỏ qua và đếm vào ghi chú, không báo lỗi. Đóng trình duyệt và dừng job Selenium/Puppeteer trước thì xoá được nhiều hơn.
- Mặc định liệt kê dung lượng từng mục rồi hỏi `y/N`. Chạy không tương tác phải thêm `-Yes`, nếu không script dừng với thông báo rõ ràng.
- `node_modules` của project cũ **không** nằm trong danh sách, vì cần người chọn project nào còn dùng: `npx npkill -d $env:USERPROFILE\projects`.

## Dữ liệu và quyền riêng tư

- Script chỉ đọc kích thước thư mục. Không gửi dữ liệu đi đâu; kết nối mạng duy nhất là lúc tải `scan.ps1`.
- Snapshot (`data\<ngày>.tsv`, 1 file/ngày, giữ 90 ngày) và report nằm trong `-StateDir`. Chạy lại cùng ngày thì ghi đè snapshot của ngày đó và so với ngày trước.
- Máy tạm thời/ephemeral (vd. runner GitHub-hosted) mất `-StateDir` sau mỗi job nên luôn là "lần đầu". Trỏ `-StateDir` tới ổ cố định nếu muốn so sánh.

## Cách quét và giới hạn

- Bộ quét viết bằng C# (biên dịch bằng `Add-Type` lúc chạy), quét song song, đi qua được đường dẫn dài > 260 ký tự (`node_modules`).
- Kích thước là **kích thước logic của file** (`Length`), không phải dung lượng cấp phát trên đĩa. Hard link (vd. `WinSxS`) bị tính nhiều lần, vì vậy mặc định không quét `C:\Windows`.
- Không đi vào symlink/junction (như `du -x`). File OneDrive chưa tải về máy (cloud-only) bị bỏ qua vì không chiếm dung lượng.
- Thư mục không đọc được (không có quyền) được liệt kê trong report; dung lượng của chúng rơi vào phần "không thấy".
- Máy bật Constrained Language Mode/AppLocker hoặc EDR chặn `Add-Type` sẽ không chạy được (script báo lỗi rõ ràng).
- Không có Full Disk Access/TCC như macOS nên không có phần phân loại "cần cấp quyền".

## Trạng thái kiểm chứng

✅ Phần **quét + report HTML** đã chạy thật trên 1 máy Windows (2026-12-08): biên dịch C# được, ra snapshot và file HTML đúng; quét `C:\Users`, `ProgramData`, `Program Files` mất 545s (chưa rõ nguyên nhân chậm).

⚠️ **Chưa chạy thử trên Windows**: so sánh 2 snapshot (cần chạy lần 2), mở bằng Chrome, và toàn bộ phần **`-Clean`** (xoá file, dừng/bật dịch vụ, `powercfg`). Script được viết trên macOS không có PowerShell nên các phần này chỉ mới rà soát bằng mắt. Lần đầu dùng `-Clean` trên một máy mới, hãy chạy `-Clean -DryRun -NoScan` để xem trước.
