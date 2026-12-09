<#
.SYNOPSIS
  Mornintor cho Windows: quét dung lượng ổ đĩa, so với lần quét trước và chỉ ra chính xác thư mục nào tăng hay giảm.

.DESCRIPTION
  Không cài đặt gì, chỉ chạy script này từ link raw trên git (xem README.md):

    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1)))

  Kết quả là 1 file HTML tự chứa (mặc định %LOCALAPPDATA%\Mornintor\reports\<ngày>.html, đường dẫn được in ra cuối cùng):
  cây thư mục + file lớn có tìm kiếm/lọc/sắp xếp, so sánh với lần quét trước, thống kê theo loại file, gợi ý dọn dẹp.
  Snapshot lưu cạnh đó (đổi bằng -StateDir) để lần sau so sánh.
  Chỉ đọc kích thước thư mục, không gửi dữ liệu đi đâu.

.PARAMETER Path
  Các thư mục/ổ cần quét. Mặc định: C:\Users, ProgramData, Program Files (cả x86), Windows\Temp, Windows\SoftwareDistribution.

.PARAMETER Vs
  Ngày snapshot cũ (yyyy-MM-dd) để so sánh. Mặc định: snapshot ngay trước hôm nay.

.PARAMETER StateDir
  Nơi lưu snapshot và report. Mặc định: %LOCALAPPDATA%\Mornintor.

.PARAMETER Out
  Đường dẫn file HTML xuất ra. Mặc định: <StateDir>\reports\<ngày>.html (kèm bản sao latest.html).

.PARAMETER Open
  Mở file HTML bằng Chrome sau khi quét xong (không thấy Chrome thì dùng trình duyệt mặc định).

.PARAMETER NoSave
  Không lưu snapshot (lần sau sẽ không có gì để so sánh). File HTML vẫn được ghi.

.PARAMETER Clean
  Dọn các thứ xoá được trước khi quét (xem -CleanItems). Mặc định liệt kê dung lượng rồi hỏi xác nhận (y/N).
  Report và snapshot phản ánh trạng thái sau khi dọn; report có thêm mục "Đã dọn".

.PARAMETER CleanItems
  Mục cần dọn, cách nhau dấu phẩy. Mặc định: temp, npm, chrome-model, firefox-cache, wu.
  Mục khác phải gọi tên: devcache (cache Selenium/Puppeteer, lần chạy sau phải tải lại), hibernate (tắt Hibernate, xoá hiberfil.sys).
  Cache/log tạo lại được, gọi tên mới chạy: browser-cache (cache Edge/Chrome), windows-logs (log Windows cũ, cần Admin), google-updater (crx_cache của Google, cần Admin).
  Các mục dữ liệu người dùng/project, chỉ chạy khi gọi tên và KHÔNG nằm trong 'all': zap-sessions (session OWASP ZAP cũ), screamingfrog (dữ liệu crawl Screaming Frog cũ),
  node-modules-old (node_modules của project không động tới từ lâu, cài lại được bằng npm ci); xem -OlderThanDays;
  node-modules-axios (xoá node_modules của project có axios, CHỈ trên máy hostname không chứa "cullat"),
  cullat-repos (CHỈ trên máy hostname chứa "cullat": xoá cả thư mục của một danh sách repo trong %USERPROFILE%\projects, riêng gravity-cullat-10-2023 chỉ xoá node_modules;
  chỉ xoá repo không có thay đổi chưa commit, không stash, không commit chưa push, repo khác thì bỏ qua và báo; 7 repo trong $CullatForceRepos được xoá cả khi có thay đổi chưa commit).
  'all' = tất cả mục còn lại.
  Mục wu và hibernate cần PowerShell chạy bằng quyền Administrator.

.PARAMETER OlderThanDays
  Với các mục dọn dữ liệu cũ (zap-sessions, screamingfrog, windows-logs): chỉ xoá thứ không được sửa trong từng đó ngày trở lên. Mặc định 30.
  Riêng node-modules-old dùng tối thiểu 90 ngày (lớn hơn nếu -OlderThanDays lớn hơn).

.PARAMETER DryRun
  Chỉ đo và liệt kê dung lượng sẽ giải phóng, không xoá gì (dùng cùng -Clean).

.PARAMETER Yes
  Không hỏi xác nhận (dùng cùng -Clean, cho chạy không tương tác).

.PARAMETER NoScan
  Chỉ dọn, bỏ qua bước quét ổ đĩa (nhanh). Report chỉ có mục "Đã dọn" (dùng cùng -Clean).

.PARAMETER Upload
  Sau khi quét xong, upload file report HTML lên công cụ S3 Upload (-UploadUrl) rồi tạo trang QR của link để mở bằng điện thoại.
  Ai có link đều xem được report (có tên thư mục và file trên máy). Chỉ upload khi có tham số này.

.PARAMETER UploadUrl
  Địa chỉ công cụ S3 Upload (POST <địa chỉ>/api/upload). Mặc định: https://s3-upload-tool.box.gravity.codes

.PARAMETER NoOtherDrives
  Không quét thêm các ổ cố định khác (D:, E:, ...) để tìm axios. Mặc định có quét; phần này chỉ tìm package, không tính vào báo cáo dung lượng.

.PARAMETER ShowMinMB
  Chỉ hiển thị thay đổi từ mức này trở lên (MB).

.PARAMETER KeepMinMB
  Chỉ lưu thư mục từ mức này trở lên vào snapshot và report (MB). Nhỏ hơn thì chi tiết hơn nhưng file lớn hơn.

.PARAMETER FileMinMB
  Ghi lại từng file từ mức này trở lên (MB) để hiện trong tab "File lớn" của report (tối đa 3000 file lớn nhất).

.PARAMETER Workers
  Số luồng quét song song.
#>
[CmdletBinding()]
param(
    [string[]]$Path,
    [string]$Vs,
    [string]$StateDir,
    [string]$Out,
    [switch]$Open,
    [switch]$NoSave,
    [switch]$Clean,
    [string[]]$CleanItems,
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$NoScan,
    [switch]$Upload,
    [string]$UploadUrl = 'https://s3-upload-tool.box.gravity.codes',
    [switch]$NoOtherDrives,
    [double]$ShowMinMB = 50,
    [double]$KeepMinMB = 1,
    [double]$FileMinMB = 20,
    [int]$Workers = 8,
    [ValidateRange(1, 36500)][int]$OlderThanDays = 30
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

$inv = [Globalization.CultureInfo]::InvariantCulture
$ShowMinKb = [long]($ShowMinMB * 1024)
$KeepMinKb = [long]($KeepMinMB * 1024)
$FileMinKb = [long]([math]::Max($FileMinMB, 1) * 1024)
$MaxFiles = 3000         # số file lớn tối đa ghi vào snapshot và report
$RetentionDays = 90
$WarnFreeGb = 30         # cảnh báo nếu ổ trống dưới mức này
$WarnDropGb = 5          # cảnh báo nếu giảm hơn mức này so với lần trước
$HomeDir = [Environment]::GetFolderPath('UserProfile')

# axios bị cài mã độc ngày 2026-03-31 (đã bị npm gỡ): 1.14.1 và 0.30.4, kéo theo plain-crypto-js@4.2.1 (RAT).
$AxiosBad = @('1.14.1', '0.30.4')
# bản mới nhất mỗi nhánh tại 2026-12-02 (đích khi nâng); cập nhật khi có bản mới
$AxiosLatest = @{ '1' = '1.22.0'; '0' = '0.36.0' }
# bản thấp nhất đã vá các advisory công bố đến 2026-11-28; thấp hơn mức này thì tính là "cần nâng"
$AxiosMinSafe = @{ '1' = '1.21.0'; '0' = '0.35.0' }

# (regex, giải thích / gợi ý, mức) - khớp mẫu đầu tiên, nên mẫu cụ thể đặt trước mẫu chung.
# Mức: s = xoá được (tự tạo lại), r = cân nhắc (cần người quyết định), k = hệ thống, không nên xoá tay.
$Hints = @(
    @('\$Recycle\.Bin', 'Thùng rác - Empty Recycle Bin', 's'),
    @('[\\/]pagefile\.sys$|[\\/]swapfile\.sys$', 'Pagefile - Windows tự quản lý, chỉnh ở System Properties > Advanced > Performance', 'k'),
    @('[\\/]hiberfil\.sys$', 'Hibernate - `powercfg /h off` nếu không dùng', 'r'),
    @('[\\/]SoftwareDistribution', 'Cache Windows Update - Disk Cleanup > Windows Update Cleanup', 's'),
    @('[\\/]ProgramData[\\/]Package Cache', 'Package cache của installer (Visual Studio, runtime) - không nên xoá tay', 'k'),
    @('[\\/]Windows[\\/]Installer', 'Windows Installer cache - không xoá tay', 'k'),
    @('[\\/]Docker[\\/]wsl|[\\/]\.docker|[\\/]Docker$', 'Docker Desktop/WSL - `docker system prune -a`, thu nhỏ ext4.vhdx', 'r'),
    @('[\\/]Packages[\\/]CanonicalGroupLimited|[\\/]AppData[\\/]Local[\\/]wsl', 'WSL distro - `wsl --list -v`, xoá distro không dùng', 'r'),
    @('[\\/]node_modules', 'node_modules - xoá ở project không dùng (npx npkill)', 'r'),
    @('[\\/]npm-cache|[\\/]AppData[\\/]Roaming[\\/]npm|[\\/]\.npm|[\\/]\.yarn|[\\/]AppData[\\/]Local[\\/](Yarn|pnpm)|[\\/]\.pnpm-store|[\\/]\.bun', 'Cache package JS - `npm cache clean --force` / `pnpm store prune`', 's'),
    @('[\\/]OptGuideOnDeviceModel|[\\/]optimization_guide_model_store', 'Model AI on-device của Chrome - xoá được, Chrome tự tải lại', 's'),
    @('[\\/]Google[\\/]GoogleUpdater|[\\/]Google[\\/]Update[\\/]', 'Cache cập nhật Google (crx_cache) - xoá được', 's'),
    @('[\\/]\.nuget|[\\/]NuGet|[\\/]\.gradle|[\\/]\.m2|[\\/]\.cargo|[\\/]\.rustup|[\\/]go[\\/]pkg|[\\/]\.pub-cache', 'Cache build/dependency - xoá được, sẽ tải lại (`dotnet nuget locals all --clear`)', 's'),
    @('[\\/]\.ollama|[\\/]ollama|[\\/]huggingface|[\\/]\.cache[\\/](lm-studio|torch)|[\\/]\.lmstudio', 'Model AI - xoá model không dùng', 'r'),
    @('[\\/]CrashDumps|[\\/]Minidump|[\\/]Windows Error Reporting|[\\/]WER|[\\/]Windows[\\/]Logs|[\\/]Windows[\\/]Panther', 'Crash dump / log Windows - xoá được', 's'),
    @('[\\/]Windows[\\/]Temp|[\\/]AppData[\\/]Local[\\/]Temp', 'Temp - xoá được (đóng ứng dụng trước)', 's'),
    @('[\\/]INetCache|[\\/]Temporary Internet Files|[\\/]Windows[\\/]WebCache', 'Cache Internet/Edge cũ - xoá được', 's'),
    @('[\\/]Microsoft[\\/]VisualStudio|[\\/]Microsoft Visual Studio|[\\/]\.vs$', 'Visual Studio - cache/component, dọn bằng Visual Studio Installer', 'r'),
    @('[\\/]AppData[\\/](Local|Roaming)[\\/](Code|Cursor)[\\/]|[\\/]\.vscode', 'VS Code/Cursor - CachedData, workspaceStorage, extension không dùng xoá được', 'r'),
    @('[\\/](Code Cache|GPUCache|ShaderCache|GrShaderCache|DawnCache|Cache_Data|CacheStorage)([\\/]|$)', 'Cache trình duyệt/Electron - xoá được', 's'),
    @('[\\/]AppData[\\/].*[\\/](Google[\\/]Chrome|Microsoft[\\/]Edge|BraveSoftware|Mozilla[\\/]Firefox)([\\/]|$)', 'Dữ liệu trình duyệt - clear cache/profile cũ', 'r'),
    @('[\\/]Slack|[\\/]Microsoft[\\/]Teams|[\\/]Packages[\\/].*Teams|[\\/]discord|[\\/]Zoom', 'Cache chat/meeting app - clear cache trong app', 'r'),
    @('[\\/]OneDrive', 'OneDrive - chuột phải > Free up space để chuyển sang online-only', 'r'),
    @('[\\/]Downloads', 'Downloads - kiểm tra file tải về', 'r'),
    @('[\\/]\.android|[\\/]Android[\\/]Sdk|[\\/]AppData[\\/]Local[\\/]Android', 'Android SDK/AVD - xoá system image, emulator không dùng', 'r'),
    @('[\\/]miniconda|[\\/]anaconda|[\\/]\.conda|[\\/]\.?venv([\\/]|$)', 'Python env - `conda clean -a`, xoá env không dùng (tạo lại bằng pip install)', 'r'),
    @('[\\/]Windows Kits|[\\/]Microsoft SDKs', 'Windows SDK - gỡ trong Apps & Features nếu không build ứng dụng native', 'r'),
    @('[\\/]Windows Defender|[\\/]EdgeWebView|[\\/]Microsoft[\\/]Edge[\\/]Application|[\\/]WindowsApps', 'Thành phần hệ thống/Store - không xoá tay (gỡ trong Settings > Apps)', 'k'),
    @('[\\/]Adobe|[\\/]steamapps|[\\/]Epic Games', 'Adobe/game - gỡ hoặc dọn cache trong ứng dụng', 'r'),
    @('[\\/]\.git([\\/]|$)', 'Lịch sử git - `git gc --aggressive`, hoặc clone nông (--depth 1)', 'r'),
    @('[\\/]\.cache|[\\/]Caches?$|[\\/]Cache$', 'Cache ứng dụng - thường xoá được', 's'),
    @('[\\/]Logs?$|[\\/]Logs?[\\/]', 'Log - xoá được', 's')
)

# ---------------------------------------------------------------- bộ quét (C# để chạy song song, nhanh hơn nhiều so với Get-ChildItem)
# Không đi vào symlink/junction (như `du -x`) và bỏ qua file OneDrive chưa tải về máy (không chiếm dung lượng).
$ScannerSource = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace Mornintor
{
    // Thống kê một thư mục (cả cây con)
    public sealed class Node
    {
        public long Bytes;
        public long Files;
        public long Newest;   // giây Unix (UTC) của file sửa gần nhất trong cây con
    }

    public sealed class BigFile
    {
        public string FullPath;
        public long Bytes;
        public long Mtime;    // giây Unix (UTC)
    }

    public class Scan
    {
        const int SplitDepth = 4;   // tách song song tới độ sâu này, sâu hơn thì quét tuần tự
        const int MaxExts = 3000;           // số đuôi file khác nhau tối đa mỗi luồng (chặn tên file lạ làm phình bộ nhớ)
        const int MaxBigFiles = 200000;
        // OFFLINE | RECALL_ON_OPEN | RECALL_ON_DATA_ACCESS
        const FileAttributes CloudOnly = (FileAttributes)(0x1000 | 0x40000 | 0x400000);
        const uint TagSymlink = 0xA000000C;
        const uint TagMountPoint = 0xA0000003;   // junction

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WIN32_FIND_DATA
        {
            public uint dwFileAttributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME ftCreationTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME ftLastAccessTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME ftLastWriteTime;
            public uint nFileSizeHigh;
            public uint nFileSizeLow;
            public uint dwReserved0;   // reparse tag khi có FILE_ATTRIBUTE_REPARSE_POINT
            public uint dwReserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string cFileName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)]
            public string cAlternateFileName;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileW(string lpFileName, out WIN32_FIND_DATA lpFindFileData);

        [DllImport("kernel32.dll")]
        static extern bool FindClose(IntPtr hFindFile);

        static readonly IntPtr InvalidHandle = new IntPtr(-1);

        struct Stat
        {
            public long Bytes;
            public long Files;
            public long Newest;
        }

        readonly string[] roots;
        readonly long keepMinBytes;
        readonly long bigFileMinBytes;
        readonly int workers;
        // trên Windows dùng \\?\ để đi qua đường dẫn dài hơn 260 ký tự (node_modules)
        readonly string prefix = Path.DirectorySeparatorChar == '\\' ? @"\\?\" : "";
        // đuôi file: mỗi luồng gom riêng (không khoá), gộp lại sau khi quét xong
        readonly List<Dictionary<string, long[]>> extParts = new List<Dictionary<string, long[]>>();
        readonly ThreadLocal<Dictionary<string, long[]>> extLocal;
        long bigCount;

        public readonly ConcurrentDictionary<string, Node> Dirs = new ConcurrentDictionary<string, Node>(StringComparer.OrdinalIgnoreCase);
        public readonly ConcurrentBag<BigFile> BigFiles = new ConcurrentBag<BigFile>();
        public readonly Dictionary<string, long[]> Exts = new Dictionary<string, long[]>(StringComparer.OrdinalIgnoreCase);   // đuôi -> { byte, số file }; đọc sau khi Done
        public readonly ConcurrentBag<string> Denied = new ConcurrentBag<string>();
        // package tìm thấy trong node_modules: { loại ("axios" hoặc "plain-crypto-js"), thư mục, phiên bản }
        public readonly ConcurrentBag<string[]> Packages = new ConcurrentBag<string[]>();
        public long DirCount;
        public long FileCount;
        public volatile string Current = "";
        public volatile bool Done;
        public volatile bool Cancel;
        public string Error;

        public Scan(string[] roots, long keepMinBytes, long bigFileMinBytes, int workers)
        {
            this.roots = roots;
            this.keepMinBytes = keepMinBytes;
            this.bigFileMinBytes = bigFileMinBytes;
            this.workers = workers < 1 ? 1 : workers;
            this.extLocal = new ThreadLocal<Dictionary<string, long[]>>(NewExtPart);
        }

        Dictionary<string, long[]> NewExtPart()
        {
            Dictionary<string, long[]> part = new Dictionary<string, long[]>(StringComparer.OrdinalIgnoreCase);
            lock (extParts) { extParts.Add(part); }
            return part;
        }

        public void Start()
        {
            // quét là việc chờ ổ đĩa: máy ít core mà luồng nền mở chậm thì quét rất lâu
            int w, io;
            ThreadPool.GetMinThreads(out w, out io);
            if (w < workers + 4) ThreadPool.SetMinThreads(workers + 4, io);
            Task.Factory.StartNew(new Action(Run), TaskCreationOptions.LongRunning);
        }

        void Run()
        {
            try
            {
                Parallel.ForEach(roots, new ParallelOptions { MaxDegreeOfParallelism = workers },
                    root => { Walk(prefix + root, 0); });
                MergeExts();
            }
            catch (Exception ex)
            {
                Error = ex.ToString();
            }
            finally
            {
                Done = true;
            }
        }

        void MergeExts()
        {
            lock (extParts)
            {
                foreach (Dictionary<string, long[]> part in extParts)
                {
                    foreach (KeyValuePair<string, long[]> kv in part)
                    {
                        long[] v;
                        if (!Exts.TryGetValue(kv.Key, out v))
                        {
                            v = new long[2];
                            Exts[kv.Key] = v;
                        }
                        v[0] += kv.Value[0];
                        v[1] += kv.Value[1];
                    }
                }
            }
        }

        string Key(string path)
        {
            if (prefix.Length > 0 && path.StartsWith(prefix, StringComparison.Ordinal)) return path.Substring(prefix.Length);
            return path;
        }

        // true nếu thư mục reparse point là symlink/junction. Loại khác (vd. thư mục OneDrive đã tải) vẫn quét.
        bool IsLink(string path)
        {
            if (prefix.Length == 0) return true;
            try
            {
                WIN32_FIND_DATA fd;
                IntPtr h = FindFirstFileW(path, out fd);
                if (h == InvalidHandle) return true;
                FindClose(h);
                return fd.dwReserved0 == TagSymlink || fd.dwReserved0 == TagMountPoint;
            }
            catch (Exception)
            {
                return true;
            }
        }

        // thời điểm sửa (giây Unix, UTC); 0 nếu không đọc được
        static long Unix(FileSystemInfo e)
        {
            try
            {
                long s = (e.LastWriteTimeUtc.Ticks - 621355968000000000L) / 10000000L;
                return s < 0 ? 0 : s;
            }
            catch (Exception)
            {
                return 0;
            }
        }

        static void AddExt(Dictionary<string, long[]> d, string name, long len)
        {
            string ext = "";
            int dot = name.LastIndexOf('.');
            if (dot >= 0 && name.Length - dot <= 12)
            {
                ext = name.Substring(dot);
                if (ext.IndexOf(' ') >= 0) ext = "";
            }
            long[] v;
            if (!d.TryGetValue(ext, out v))
            {
                if (d.Count >= MaxExts)
                {
                    ext = "~";
                    if (!d.TryGetValue(ext, out v)) { v = new long[2]; d[ext] = v; }
                }
                else
                {
                    v = new long[2];
                    d[ext] = v;
                }
            }
            v[0] += len;
            v[1]++;
        }

        // đọc "version" cấp cao nhất của package.json: khoá "version" đầu tiên có giá trị chuỗi
        static string ReadVersion(string file)
        {
            try
            {
                string text = File.ReadAllText(file);
                int start = 0;
                while (true)
                {
                    int i = text.IndexOf("\"version\"", start, StringComparison.Ordinal);
                    if (i < 0) return "";
                    int j = i + 9;
                    while (j < text.Length && char.IsWhiteSpace(text[j])) j++;
                    if (j < text.Length && text[j] == ':')
                    {
                        j++;
                        while (j < text.Length && char.IsWhiteSpace(text[j])) j++;
                        if (j < text.Length && text[j] == '"')
                        {
                            int k = text.IndexOf('"', j + 1);
                            if (k > j) return text.Substring(j + 1, k - j - 1);
                        }
                    }
                    start = i + 9;
                }
            }
            catch (Exception)
            {
                return "";
            }
        }

        static void Merge(ref Stat to, Stat from)
        {
            to.Bytes += from.Bytes;
            to.Files += from.Files;
            if (from.Newest > to.Newest) to.Newest = from.Newest;
        }

        // Trả về thống kê của cả cây thư mục. Thư mục >= keepMinBytes (và root) được ghi vào Dirs,
        // file >= bigFileMinBytes được ghi vào BigFiles.
        Stat Walk(string dir, int depth)
        {
            Stat st = new Stat();
            if (Cancel) return st;
            Interlocked.Increment(ref DirCount);
            if (depth <= 3) Current = Key(dir);
            long files = 0;
            Dictionary<string, long[]> exts = null;
            List<string> subs = new List<string>();
            try
            {
                foreach (FileSystemInfo e in new DirectoryInfo(dir).EnumerateFileSystemInfos())
                {
                    FileAttributes a = e.Attributes;
                    if ((a & FileAttributes.Directory) != 0)
                    {
                        if ((a & CloudOnly) != 0) continue;
                        if ((a & FileAttributes.ReparsePoint) != 0 && IsLink(e.FullName)) continue;
                        subs.Add(e.FullName);
                        if (string.Equals(e.Name, "plain-crypto-js", StringComparison.OrdinalIgnoreCase) && dir.EndsWith("\\node_modules", StringComparison.OrdinalIgnoreCase))
                            Packages.Add(new string[] { "plain-crypto-js", Key(e.FullName), "" });
                    }
                    else if ((a & CloudOnly) == 0)
                    {
                        long len = 0;
                        try { len = ((FileInfo)e).Length; }
                        catch (IOException) { }
                        long mt = Unix(e);
                        files++;
                        st.Bytes += len;
                        if (mt > st.Newest) st.Newest = mt;
                        if (exts == null) exts = extLocal.Value;
                        AddExt(exts, e.Name, len);
                        if (len < 1048576 && string.Equals(e.Name, "package.json", StringComparison.OrdinalIgnoreCase) && dir.EndsWith("\\node_modules\\axios", StringComparison.OrdinalIgnoreCase))
                            Packages.Add(new string[] { "axios", Key(dir), ReadVersion(e.FullName) });
                        if (len >= bigFileMinBytes && Interlocked.Increment(ref bigCount) <= MaxBigFiles)
                        {
                            BigFile bf = new BigFile();
                            bf.FullPath = Key(e.FullName);
                            bf.Bytes = len;
                            bf.Mtime = mt;
                            BigFiles.Add(bf);
                        }
                    }
                }
            }
            catch (UnauthorizedAccessException) { Denied.Add(Key(dir)); }
            catch (System.Security.SecurityException) { Denied.Add(Key(dir)); }
            catch (IOException) { }   // thư mục biến mất giữa chừng, đường dẫn quá dài...

            Interlocked.Add(ref FileCount, files);
            st.Files = files;

            if (depth < SplitDepth && subs.Count > 1)
            {
                Stat[] sub = new Stat[subs.Count];
                Parallel.For(0, subs.Count, new ParallelOptions { MaxDegreeOfParallelism = workers },
                    idx => { sub[idx] = Walk(subs[idx], depth + 1); });
                for (int j = 0; j < sub.Length; j++) Merge(ref st, sub[j]);
            }
            else
            {
                foreach (string s in subs) Merge(ref st, Walk(s, depth + 1));
            }

            if (st.Bytes >= keepMinBytes || depth == 0)
            {
                Node node = new Node();
                node.Bytes = st.Bytes;
                node.Files = st.Files;
                node.Newest = st.Newest;
                Dirs[Key(dir)] = node;
            }
            return st;
        }
    }

    // Dọn NỘI DUNG một thư mục (giữ lại chính thư mục gốc). Chạy tuần tự, không đi theo symlink/junction.
    public class Cleaner
    {
        readonly string prefix = Path.DirectorySeparatorChar == '\\' ? @"\\?\" : "";
        readonly bool dryRun;
        readonly DateTime cutoff;   // chỉ xóa file có LastWriteTime cũ hơn mốc này (DateTime.MaxValue = xóa hết)

        public long Bytes;    // dung lượng đã xóa (hoặc sẽ xóa nếu dryRun)
        public long Files;
        public long Failed;   // file không xóa được (đang được dùng, thiếu quyền...)

        public Cleaner(bool dryRun, DateTime cutoff)
        {
            this.dryRun = dryRun;
            this.cutoff = cutoff;
        }

        public void Run(string path)
        {
            string full = Path.GetFullPath(path);
            string root = Path.GetPathRoot(full);
            if (full.Length <= root.Length) throw new ArgumentException("Từ chối dọn gốc ổ đĩa: " + full);
            if (!Directory.Exists(full)) return;
            Clear(prefix + full, true);
        }

        // true nếu thư mục rỗng sau khi dọn
        bool Clear(string dir, bool keepSelf)
        {
            // đọc trước khi xóa nội dung vì xóa file làm đổi mtime của chính thư mục
            DateTime dirTime;
            try
            {
                dirTime = Directory.GetLastWriteTime(dir);
            }
            catch (UnauthorizedAccessException) { return false; }   // thư mục của TrustedInstaller... không đọc được thuộc tính: bỏ qua thư mục này
            catch (IOException) { return false; }
            List<FileSystemInfo> entries;
            try
            {
                entries = new List<FileSystemInfo>(new DirectoryInfo(dir).EnumerateFileSystemInfos());
            }
            catch (UnauthorizedAccessException) { return false; }
            catch (IOException) { return false; }

            bool empty = true;
            foreach (FileSystemInfo e in entries)
            {
                try
                {
                    FileAttributes a = e.Attributes;
                    if ((a & FileAttributes.Directory) != 0)
                    {
                        if ((a & FileAttributes.ReparsePoint) != 0)
                        {
                            // symlink/junction: chỉ gỡ chính liên kết, không đi vào bên trong
                            if (e.LastWriteTime >= cutoff || !RemoveDir(e.FullName)) empty = false;
                        }
                        else if (!Clear(e.FullName, false))
                        {
                            empty = false;
                        }
                    }
                    else if (!RemoveFile((FileInfo)e, a))
                    {
                        empty = false;
                    }
                }
                catch (UnauthorizedAccessException) { empty = false; }   // một mục không truy cập được thì bỏ qua mục đó, không dừng cả lần dọn
                catch (IOException) { empty = false; }
            }
            if (!keepSelf && empty && (dirTime >= cutoff || !RemoveDir(dir))) empty = false;
            return empty;
        }

        bool RemoveFile(FileInfo f, FileAttributes a)
        {
            if (f.LastWriteTime >= cutoff) return false;
            long len = 0;
            try { len = f.Length; }
            catch (IOException) { }
            if (!dryRun)
            {
                try
                {
                    if ((a & FileAttributes.ReadOnly) != 0) File.SetAttributes(f.FullName, FileAttributes.Normal);
                    File.Delete(f.FullName);
                }
                catch (UnauthorizedAccessException) { Failed++; return false; }
                catch (IOException) { Failed++; return false; }
            }
            Bytes += len;
            Files++;
            return true;
        }

        bool RemoveDir(string dir)
        {
            if (dryRun) return true;
            try
            {
                Directory.Delete(dir, false);
                return true;
            }
            catch (UnauthorizedAccessException) { return false; }
            catch (IOException) { return false; }
        }
    }
}
'@

# ---------------------------------------------------------------- helpers
function Format-Kb([long]$kb) {
    $v = [math]::Abs($kb) / 1024.0
    if ($v -lt 1024) { return ($v.ToString('F0', $inv) + ' MB') }
    $v = $v / 1024
    if ($v -lt 1024) { return ($v.ToString('F1', $inv) + ' GB') }
    return (($v / 1024).ToString('F1', $inv) + ' TB')
}

function Format-DeltaKb([long]$kb) {
    if ($kb -eq 0) { return '0' }
    if ($kb -gt 0) { return '+' + (Format-Kb $kb) }
    return '-' + (Format-Kb $kb)
}

function Resolve-Root([string]$p) {
    $full = [IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p))
    $root = [IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) { $full = $full.TrimEnd([char[]]'\/') }
    return $full
}

# ---------------------------------------------------------------- snapshot (TSV)
# Định dạng 2: dòng '#key=value', rồi 'D<tab>KB<tab>số file<tab>mtime<tab>đường dẫn' (thư mục) và 'F<tab>KB<tab>mtime<tab>đường dẫn' (file lớn).
# Định dạng 1 (bản cũ) chỉ có 'KB<tab>đường dẫn' cho thư mục; vẫn đọc được để so sánh.
function Get-SnapshotDates([string]$dataDir) {
    if (-not (Test-Path -LiteralPath $dataDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dataDir -Filter '*.tsv' | ForEach-Object { $_.BaseName } | Sort-Object)
}

function Save-Snapshot($snap, [string]$file) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('#mornintor-win=2')
    $lines.Add('#time=' + $snap.Time)
    $lines.Add('#seconds=' + $snap.Seconds)
    $lines.Add('#drive=' + $snap.Drive)
    $lines.Add('#total_kb=' + $snap.TotalKb)
    $lines.Add('#free_kb=' + $snap.FreeKb)
    $lines.Add('#used_kb=' + $snap.UsedKb)
    $lines.Add('#roots=' + ($snap.Roots -join '|'))
    $lines.Add('#keep_min_kb=' + $snap.KeepMinKb)
    $lines.Add('#file_min_kb=' + $snap.FileMinKb)
    foreach ($kv in $snap.Dirs.GetEnumerator()) {
        $v = $kv.Value
        $lines.Add('D' + "`t" + $v[0] + "`t" + $v[1] + "`t" + $v[2] + "`t" + $kv.Key)
    }
    foreach ($kv in $snap.Files.GetEnumerator()) {
        $v = $kv.Value
        $lines.Add('F' + "`t" + $v[0] + "`t" + $v[1] + "`t" + $kv.Key)
    }
    [IO.File]::WriteAllLines($file, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-Snapshot([string]$file, [string]$date) {
    $dirs = @{}
    $files = @{}
    $meta = @{}
    $tab = [char[]]@("`t")
    foreach ($line in [IO.File]::ReadAllLines($file)) {
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) {
            $i = $line.IndexOf('=')
            if ($i -gt 0) { $meta[$line.Substring(1, $i - 1)] = $line.Substring($i + 1) }
        } elseif ($line.StartsWith("D`t")) {
            $p = $line.Split($tab, 5)
            if ($p.Count -eq 5) { $dirs[$p[4]] = [long[]]@([long]$p[1], [long]$p[2], [long]$p[3]) }
        } elseif ($line.StartsWith("F`t")) {
            $p = $line.Split($tab, 4)
            if ($p.Count -eq 4) { $files[$p[3]] = [long[]]@([long]$p[1], [long]$p[2]) }
        } else {
            $i = $line.IndexOf("`t")
            if ($i -gt 0) { $dirs[$line.Substring($i + 1)] = [long[]]@([long]$line.Substring(0, $i), 0, 0) }
        }
    }
    $keep = 10240L   # snapshot cũ không ghi ngưỡng: bản đầu tiên dùng 10 MB
    if ($meta.ContainsKey('keep_min_kb')) { $keep = [long]$meta['keep_min_kb'] }
    $fileMin = 0L
    if ($meta.ContainsKey('file_min_kb')) { $fileMin = [long]$meta['file_min_kb'] }
    return [pscustomobject]@{
        Date      = $date
        Time      = $meta['time']
        Seconds   = [int]$meta['seconds']
        Drive     = $meta['drive']
        TotalKb   = [long]$meta['total_kb']
        FreeKb    = [long]$meta['free_kb']
        UsedKb    = [long]$meta['used_kb']
        Roots     = [string[]]@($meta['roots'] -split '\|')
        Dirs      = $dirs
        Files     = $files
        KeepMinKb = $keep
        FileMinKb = $fileMin
        HasFiles  = $meta.ContainsKey('file_min_kb')
    }
}

# ---------------------------------------------------------------- report HTML (1 file tự chứa, không gọi tài nguyên ngoài)
function Get-Html([string]$s) {
    return [Net.WebUtility]::HtmlEncode($s)
}

# chuỗi JSON: thoát \ " ký tự điều khiển, và < > & để chuỗi nhúng trong <script> không bị cắt ngang
function ConvertTo-JsStr([string]$s) {
    $r = $s.Replace('\', '\\').Replace('"', '\"')
    if ($r -match '[\u0000-\u001f<>&\u2028\u2029]') {
        $r = [regex]::Replace($r, '[\u0000-\u001f<>&\u2028\u2029]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
    }
    return '"' + $r + '"'
}

# đường dẫn dùng '/' trong JSON (tên file Windows không chứa '/', nên không mất thông tin và đỡ phải thoát dấu '\')
function ConvertTo-JsPath([string]$p) {
    return ConvertTo-JsStr ($p.Replace('\', '/'))
}

function Test-UnderRoot([string]$p, [string[]]$rootList) {
    foreach ($r in $rootList) {
        if ($p.Equals($r, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($p.StartsWith($r.TrimEnd([char]'\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# CSS cho trang chỉ có kết quả dọn dẹp (-NoScan). Report đầy đủ có CSS riêng trong $HtmlApp.
$HtmlCss = @'
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--card:#fff;--line:#e7e5e4}
@media (prefers-color-scheme:dark){:root{--bg:#171412;--fg:#f5f5f4;--muted:#a8a29e;--card:#201c1a;--line:#3a3532}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,"Segoe UI",sans-serif}
main{max-width:1000px;margin:0 auto;padding:24px 16px 48px}
h1{font-size:22px;margin:0 0 4px}
h2{font-size:17px;margin:32px 0 8px;padding-bottom:6px;border-bottom:1px solid var(--line)}
.hint{color:var(--muted);font-size:13px;font-style:italic}
table{border-collapse:collapse;width:100%;font-size:14px}
th,td{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}
th{color:var(--muted);font-weight:500}
'@

# Report đầy đủ: 1 trang JavaScript tự chứa. Dữ liệu nhúng dạng JSON ở chỗ __DATA__, tiêu đề ở __TITLE__.
$HtmlApp = @'
<!doctype html>
<html lang="vi">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>__TITLE__</title>
<style>
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--card:#fff;--line:#e7e5e4;--code:#f5f5f4;--bad:#b91c1c;--good:#15803d;--accent:#2563eb;--sel:#dbeafe;--hover:#f5f5f4;--hit:#fde68a;--warn-bg:#fef3c7;--warn-fg:#92400e;--lv-s:#15803d;--lv-r:#b45309;--lv-k:#6b7280;--bar:#93c5fd;--c0:#4e79a7;--c1:#f28e2b;--c2:#e15759;--c3:#76b7b2;--c4:#59a14f;--c5:#edc948;--c6:#b07aa1;--c7:#ff9da7;--c8:#9c755f;--cx:#bab0ac}
@media (prefers-color-scheme:dark){:root{--bg:#171412;--fg:#f5f5f4;--muted:#a8a29e;--card:#201c1a;--line:#3a3532;--code:#2a2523;--bad:#f87171;--good:#4ade80;--accent:#60a5fa;--sel:#1e3a5f;--hover:#2a2523;--hit:#854d0e;--warn-bg:#3b2f10;--warn-fg:#fcd34d;--lv-s:#4ade80;--lv-r:#fbbf24;--lv-k:#9ca3af;--bar:#2f5d8f}}
*{box-sizing:border-box}
[hidden]{display:none!important}
html,body{height:100%}
body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.45 system-ui,"Segoe UI",sans-serif}
code{background:var(--code);padding:1px 5px;border-radius:4px;font:12.5px Consolas,"Cascadia Mono",monospace;word-break:break-all}
button,select,input{font:inherit;color:inherit}
button{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:3px 10px;cursor:pointer}
button:hover{background:var(--hover)}
button.link{border:0;background:none;padding:0;color:var(--accent);text-align:left;cursor:pointer}
button.link:hover{text-decoration:underline;background:none}
select{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:3px 6px}
.mut{color:var(--muted)}
#app{display:flex;flex-direction:column;height:100%}
#top{flex:none;border-bottom:1px solid var(--line);background:var(--card);padding:8px 16px 0}
.line1{display:flex;flex-wrap:wrap;align-items:baseline;gap:4px 16px}
h1{font-size:17px;margin:0}
#chips{display:flex;flex-wrap:wrap;gap:4px 14px;color:var(--muted);font-size:13px}
#chips b{color:var(--fg)}
.line2{display:flex;flex-wrap:wrap;align-items:center;gap:6px 16px;margin-top:6px}
#tabs{display:flex;flex-wrap:wrap;gap:2px}
#tabs button{border:0;border-bottom:2px solid transparent;border-radius:0;background:none;padding:6px 12px;color:var(--muted)}
#tabs button.on{color:var(--fg);border-bottom-color:var(--accent);font-weight:600}
#tabs button:hover{color:var(--fg)}
.search{display:flex;gap:4px;flex:1;min-width:260px;max-width:640px;margin-left:auto;padding-bottom:4px}
.search input{flex:1;min-width:0;background:var(--bg);border:1px solid var(--line);border-radius:6px;padding:5px 10px}
.search input:focus{outline:2px solid var(--accent);outline-offset:-1px}
.qerr{color:var(--bad);font-size:12px;padding:2px 0 4px}
.qhelp{font-size:13px;padding:6px 0 10px}
.qhelp table{border-collapse:collapse}
.qhelp td{padding:2px 14px 2px 0;vertical-align:top}
.tab{flex:1;min-height:0;overflow:auto;padding:12px 16px 32px}
#tab-tree{display:flex;flex-direction:column;padding-bottom:12px;overflow:hidden}
.tools{flex:none;display:flex;flex-wrap:wrap;align-items:center;gap:6px 12px;padding-bottom:8px;font-size:13px}
.tools label{display:inline-flex;align-items:center;gap:4px;cursor:pointer;white-space:nowrap}
.tools .sep{width:1px;height:18px;background:var(--line)}
.tools .info{margin-left:auto;color:var(--muted)}
.split{flex:1;min-height:0;display:flex;gap:12px}
.treewrap{flex:1;min-width:0;display:flex;flex-direction:column;border:1px solid var(--line);border-radius:8px;background:var(--card);overflow:hidden}
#vp{flex:1;min-height:0;overflow:auto;position:relative;outline:none}
#sizer{position:relative}
#win{position:absolute;left:0;right:0;top:0}
#empty{padding:24px;color:var(--muted)}
#detail{flex:none;width:340px;overflow:auto;border:1px solid var(--line);border-radius:8px;background:var(--card);padding:12px 14px;font-size:13px}
#detail h3{font-size:14px;margin:0 0 6px;word-break:break-all}
#detail h4{font-size:12px;margin:14px 0 4px;color:var(--muted);font-weight:600;text-transform:uppercase;letter-spacing:.03em}
#detail .crumbs{margin:0 0 8px;line-height:1.7}
#detail .crumbs button{padding:0 2px}
#detail dl{display:grid;grid-template-columns:auto 1fr;gap:2px 12px;margin:6px 0}
#detail dt{color:var(--muted)}
#detail dd{margin:0}
#detail .acts{display:flex;flex-wrap:wrap;gap:6px;margin:10px 0}
.kid{display:grid;grid-template-columns:1fr 64px;gap:0 8px;align-items:center;padding:1px 0}
.kid .nm{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.kid .bar2{grid-column:1/3;height:3px;background:var(--line);border-radius:2px;overflow:hidden;margin-bottom:3px}
.kid .bar2 i{display:block;height:100%;background:var(--bar)}
.row{display:grid;grid-template-columns:minmax(180px,1fr) 128px 96px 92px 74px 108px;align-items:center;height:28px;padding:0 8px;white-space:nowrap}
.nodelta .row{grid-template-columns:minmax(180px,1fr) 128px 96px 74px 108px}
.row>div{overflow:hidden;text-overflow:ellipsis;padding-right:8px}
.row.head{background:var(--code);color:var(--muted);font-size:12px;border-bottom:1px solid var(--line);flex:none;padding-right:20px}
.row.head div{cursor:pointer;user-select:none}
.row.head div:hover{color:var(--fg)}
.row.head .on{color:var(--fg);font-weight:600}
.c-sz,.c-d,.c-f,.c-m,.head .c-bar{text-align:right}
.body .row:hover{background:var(--hover)}
.body .row.sel{background:var(--sel)}
.c-nm{display:flex;align-items:center;gap:4px;min-width:0}
.c-nm .lbl{overflow:hidden;text-overflow:ellipsis}
.tg{flex:none;width:16px;text-align:center;color:var(--muted);cursor:pointer;font-size:11px}
.ic{flex:none;font-size:13px}
.c-bar{display:flex;align-items:center;gap:6px}
.c-bar .bar{flex:1;height:6px;background:var(--line);border-radius:3px;overflow:hidden}
.c-bar .bar i{display:block;height:100%;background:var(--bar)}
.c-bar .pc{width:30px;text-align:right;color:var(--muted);font-size:12px}
mark{background:var(--hit);color:inherit;border-radius:2px}
.tag{flex:none;white-space:nowrap;font-size:11px;padding:0 6px;border-radius:9px;border:1px solid currentColor;line-height:16px}
.lv-s{color:var(--lv-s)}.lv-r{color:var(--lv-r)}.lv-k{color:var(--lv-k)}
.t-new{color:var(--bad)}.t-gone{color:var(--good)}
.gone .lbl{text-decoration:line-through;color:var(--muted)}
.d{font-weight:600;white-space:nowrap}
.d.bad{color:var(--bad)}.d.good{color:var(--good)}.d.zero{color:var(--muted);font-weight:400}
.stale{color:var(--muted)}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:10px;margin:0 0 14px}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:10px 14px}
.card .k{color:var(--muted);font-size:12px}
.card .v{font-size:22px;font-weight:600}
.card .s{color:var(--muted);font-size:12px}
.warn{background:var(--warn-bg);color:var(--warn-fg);border-radius:8px;padding:8px 12px;margin:8px 0}
.note{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:8px 12px;margin:10px 0;font-size:13px}
h2{font-size:15px;margin:22px 0 8px;padding-bottom:5px;border-bottom:1px solid var(--line)}
h2:first-child{margin-top:0}
.comp{display:flex;height:22px;border-radius:6px;overflow:hidden;background:var(--line);margin:8px 0}
.comp i{display:block;height:100%;cursor:pointer;min-width:1px}
.legend{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:2px 16px;font-size:13px}
.legend .sw{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px}
table{border-collapse:collapse;width:100%;font-size:13px}
th,td{text-align:left;padding:5px 8px;border-bottom:1px solid var(--line);vertical-align:top}
th{color:var(--muted);font-weight:500;white-space:nowrap}
th.s{cursor:pointer;user-select:none}
th.s:hover{color:var(--fg)}
th.on{color:var(--fg);font-weight:600}
td.n,th.n{text-align:right;white-space:nowrap}
td.p{word-break:break-all}
.hint{color:var(--muted);font-size:12px;font-style:italic}
.grp{background:var(--card);border:1px solid var(--line);border-radius:8px;margin:8px 0}
.grp>summary{cursor:pointer;padding:8px 12px;display:flex;flex-wrap:wrap;align-items:baseline;gap:4px 12px}
.grp>summary b{font-size:15px}
.grp .body2{padding:0 12px 10px}
.grp table{table-layout:fixed}
.grp td:nth-child(1){width:92px}
.grp td:nth-child(3){width:120px}
.grp td:nth-child(4){width:150px}
.bar3{display:inline-block;width:80px;height:6px;background:var(--line);border-radius:3px;vertical-align:middle;overflow:hidden}
.bar3 i{display:block;height:100%;background:var(--bar)}
.more{color:var(--muted);padding:6px 8px}
.alert{background:#fee2e2;color:#991b1b;border:1px solid #fca5a5;border-radius:8px;padding:10px 14px;margin:8px 0}
.alert ul{margin:6px 0 0;padding-left:20px}
.alert code{color:inherit}
.okbox{background:#dcfce7;color:#166534;border:1px solid #86efac;border-radius:8px;padding:10px 14px;margin:8px 0;font-size:13px}
@media (prefers-color-scheme:dark){.alert{background:#450a0a;color:#fecaca;border-color:#7f1d1d}.okbox{background:#052e16;color:#bbf7d0;border-color:#14532d}}
@media (max-width:1100px){.split{flex-direction:column}#detail{width:auto;max-height:42%}}
@media (max-width:760px){.row,.nodelta .row{grid-template-columns:minmax(120px,1fr) 78px 92px}.nodelta .row{grid-template-columns:minmax(120px,1fr) 78px}.c-bar,.c-f,.c-m{display:none}}
</style>
</head>
<body>
<div id="app">
<header id="top">
  <div class="line1"><h1 id="h1"></h1><div id="chips"></div></div>
  <div class="line2">
    <nav id="tabs"></nav>
    <div class="search"><input id="q" type="search" placeholder="Tìm: node_modules, &gt;500mb, +100mb, old:90d, ext:vhdx ...  (phím /)" autocomplete="off" spellcheck="false"><button id="qh" title="Cú pháp tìm kiếm">?</button></div>
  </div>
  <div id="qerr" class="qerr" hidden></div>
  <div id="qhelp" class="qhelp" hidden>
    <table>
      <tr><td><code>node_modules</code></td><td>tên thư mục/file chứa chữ đó</td></tr>
      <tr><td><code>selenium driver</code></td><td>nhiều từ: các từ đầu nằm trong đường dẫn, từ cuối khớp tên thư mục/file</td></tr>
      <tr><td><code>!cache</code></td><td>loại trừ tên chứa chữ đó</td></tr>
      <tr><td><code>&gt;500mb</code> <code>&lt;10mb</code></td><td>dung lượng lớn hơn / nhỏ hơn (kb, mb, gb, tb)</td></tr>
      <tr><td><code>+100mb</code> <code>-100mb</code></td><td>tăng / giảm từ 100 MB so với lần quét trước</td></tr>
      <tr><td><code>old:90d</code> <code>new:7d</code></td><td>không sửa 90 ngày / có sửa trong 7 ngày (d ngày, w tuần, m tháng, y năm)</td></tr>
      <tr><td><code>ext:vhdx</code></td><td>file có đuôi .vhdx</td></tr>
      <tr><td><code>re:\.(zip|7z)$</code></td><td>biểu thức chính quy trên đường dẫn đầy đủ</td></tr>
    </table>
  </div>
</header>

<section id="tab-overview" class="tab" hidden></section>

<section id="tab-tree" class="tab" hidden>
  <div class="tools">
    <label>Tối thiểu <select id="o-min">
      <option value="0">tất cả</option><option value="1024">1 MB</option><option value="10240">10 MB</option><option value="51200">50 MB</option>
      <option value="102400">100 MB</option><option value="512000">500 MB</option><option value="1048576">1 GB</option><option value="5242880">5 GB</option>
    </select></label>
    <label title="Gộp chuỗi thư mục chỉ có một nhánh chiếm &ge; 90% thành một dòng"><input type="checkbox" id="o-compact" checked> Gộp chuỗi</label>
    <label><input type="checkbox" id="o-files" checked> File lớn</label>
    <label id="o-changed-l" title="Chỉ các nhánh có thay đổi so với lần quét trước"><input type="checkbox" id="o-changed"> Chỉ thay đổi</label>
    <span class="sep"></span>
    <button id="b-1">Mở 1 cấp</button>
    <button id="b-big">Mở &ge; 1 GB</button>
    <button id="b-all">Mở tất cả</button>
    <button id="b-none">Thu gọn</button>
    <span class="info" id="info"></span>
  </div>
  <div class="split">
    <div class="treewrap" id="treewrap">
      <div class="row head" id="thead"></div>
      <div id="vp" class="body" tabindex="0"><div id="sizer"><div id="win"></div></div><div id="empty" hidden>Không có mục nào khớp bộ lọc.</div></div>
    </div>
    <aside id="detail"></aside>
  </div>
</section>

<section id="tab-changes" class="tab" hidden></section>
<section id="tab-files" class="tab" hidden></section>
<section id="tab-types" class="tab" hidden></section>
<section id="tab-clean" class="tab" hidden></section>
<section id="tab-axios" class="tab" hidden></section>
</div>

<script id="data" type="application/json">__DATA__</script>
<script>
(function () {
'use strict';

// ------------------------------------------------------------ tiện ích
var ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
function esc(s) { return String(s).replace(/[&<>"']/g, function (c) { return ESC[c]; }); }
function $(id) { return document.getElementById(id); }
function win(p) { return p.replace(/\//g, '\\'); }
function p2(n) { return n < 10 ? '0' + n : '' + n; }
var GB = 1024 * 1024;

function fmtKb(kb) {
  var a = Math.abs(kb);
  if (a >= GB * 1024) return (a / GB / 1024).toFixed(1) + ' TB';
  if (a >= GB) return (a / GB).toFixed(1) + ' GB';
  if (a >= 1024) { var m = a / 1024; return (m >= 100 ? m.toFixed(0) : m.toFixed(1)) + ' MB'; }
  return Math.round(a) + ' KB';
}
function fmtDelta(kb) { return kb === 0 ? '0' : (kb > 0 ? '+' : '−') + fmtKb(kb); }
function fmtN(n) { return Number(n).toLocaleString(); }
function fmtDate(sec) {
  if (!sec) return '—';
  var d = new Date(sec * 1000);
  return d.getFullYear() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate());
}
function ageDays(sec) { return (D.sec - sec) / 86400; }
function ago(sec) {
  if (!sec) return '—';
  var d = Math.floor(ageDays(sec));
  if (d < 1) return 'hôm nay';
  if (d < 31) return d + ' ngày trước';
  if (d < 365) return Math.floor(d / 30) + ' tháng trước';
  return Math.floor(d / 365) + ' năm trước';
}
// goodUp: tăng là tốt (vd. dung lượng trống). Mặc định tăng là xấu.
function dHtml(kb, goodUp) {
  if (kb === null || kb === undefined) return '<span class="mut">—</span>';
  var cls = kb === 0 ? 'zero' : ((kb > 0) === !!goodUp ? 'good' : 'bad');
  return '<span class="d ' + cls + '">' + esc(fmtDelta(kb)) + '</span>';
}
function hintHtml(t) { return esc(t).replace(/`([^`]+)`/g, '<code>$1</code>'); }
function psq(p) { return "'" + win(p).replace(/'/g, "''") + "'"; }
// PowerShell coi cả dấu nháy cong là dấu nháy đơn nên không thể trích dẫn an toàn
function rmCmd(n) {
  if (/[\u2018-\u201B]/.test(n.p)) return null;
  return 'Remove-Item -LiteralPath ' + psq(n.p) + (n.isFile ? '' : ' -Recurse') + ' -Force';
}

var D = JSON.parse($('data').textContent);
var old = D.old;
var showKb = D.opts.showMinKb;
var keepKb = D.opts.keepMinKb;
var fileKb = D.opts.fileMinKb;

// ------------------------------------------------------------ axios: kiểm kê phiên bản + dấu vết bản bị cài mã độc
var AX = D.axios || { items: [], ioc: [], drives: [], bad: [], latest: {}, minSafe: {} };
function verKey(v) { var m = /^(\d+)\.(\d+)\.(\d+)/.exec(v || ''); return m ? [+m[1], +m[2], +m[3]] : null; }
function verCmp(x, y) { for (var i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1; return 0; }
function axStatus(kind, ver) {
  if (kind === 'plain-crypto-js' || AX.bad.indexOf(ver) >= 0) return 'bad';
  var v = verKey(ver);
  if (!v) return 'unk';
  var min = verKey((AX.minSafe || {})[v[0] === 0 ? '0' : '1']);
  return min && verCmp(v, min) < 0 ? 'old' : 'ok';
}
var axRows = AX.items.map(function (r) {
  var p = r[1], low = p.toLowerCase(), i = low.indexOf('/node_modules/');
  var rest = i >= 0 ? p.slice(i + 14) : '';
  var restLow = rest.toLowerCase(), nested = restLow.indexOf('/node_modules/') >= 0;
  return { kind: r[0], path: p, lc: low, ver: r[2], proj: i >= 0 ? p.slice(0, i) : p, nested: nested,
    host: nested ? rest.slice(0, restLow.lastIndexOf('/node_modules/')) : '', st: axStatus(r[0], r[2]), removed: r[3] === 'removed' };
});
var axBadCount = axRows.filter(function (r) { return r.st === 'bad'; }).length;
var axAlert = axBadCount > 0 || AX.ioc.length > 0;

// ------------------------------------------------------------ mô hình dữ liệu
var nodes = new Map(), all = [], fileNodes = [], tops = [];
var fileRoots = new Set((D.fileRoots || []).map(function (p) { return p.toLowerCase(); }));

// Vùng không nằm trong các vùng quét của snapshot cũ thì không có gì để so sánh (không tính là "mới")
var oldRoots = old && old.roots && old.roots.length ? old.roots.map(function (r) { return r.toLowerCase().replace(/\/$/, ''); }) : null;
function inOldRoots(lc) {
  if (!oldRoots) return true;
  for (var i = 0; i < oldRoots.length; i++) if (lc === oldRoots[i] || lc.indexOf(oldRoots[i] + '/') === 0) return true;
  return false;
}
function addNode(p, kb, files, newest, okb, isFile, thrNew, thrOld) {
  var lc = p.toLowerCase();
  if (nodes.has(lc)) return;
  var n = { p: p, lc: lc, name: '', nl: '', kb: kb < 0 ? 0 : kb, okb: okb, files: files, newest: newest, isFile: isFile,
    gone: kb < 0, kids: [], parent: null, delta: null, isNew: false, h: undefined, vis: false, hit: false, anyKid: false };
  if (old && inOldRoots(lc)) {
    if (kb >= 0 && okb >= 0) n.delta = kb - okb;
    else if (kb >= 0) { if (kb >= thrOld) { n.delta = kb; n.isNew = true; } }
    else if (okb >= thrNew) n.delta = -okb;
  }
  nodes.set(lc, n); all.push(n);
  if (isFile) fileNodes.push(n);
}
(function build() {
  var oldKeep = old ? old.keepMinKb : 0;
  var oldFile = old && old.hasFiles ? old.fileMinKb : Infinity;
  D.dirs.forEach(function (r) { addNode(r[0], r[1], r[2], r[3], r[4], fileRoots.has(r[0].toLowerCase()), keepKb, oldKeep); });
  D.files.forEach(function (r) { addNode(r[0], r[1], 1, r[2], r[3], true, fileKb, oldFile); });
  all.forEach(function (n) {
    var lc = n.lc, i = lc.lastIndexOf('/'), par = null;
    while (i > 0) {
      var c = lc.slice(0, i);
      par = nodes.get(c) || nodes.get(c + '/') || null;
      if (par && par !== n) break;
      par = null;
      i = lc.lastIndexOf('/', i - 1);
    }
    if (par) { n.parent = par; par.kids.push(n); n.name = win(n.p.slice(par.p.length).replace(/^\//, '')); }
    else { tops.push(n); n.name = win(n.p); }
    n.nl = n.name.toLowerCase();
  });
})();

var HINTS = D.hints.map(function (h) {
  var re = null;
  try { re = new RegExp(h[0], 'i'); } catch (e) { re = null; }
  return { re: re, text: h[1], lv: h[2] };
});
function hintOf(n) {
  if (n.h === undefined) {
    n.h = null;
    for (var i = 0; i < HINTS.length; i++) {
      if (HINTS[i].re && HINTS[i].re.test(n.p)) { n.h = { idx: i, text: HINTS[i].text, lv: HINTS[i].lv }; break; }
    }
  }
  return n.h;
}
var LV = { s: 'xoá được', r: 'xem lại', k: 'giữ' };

// ------------------------------------------------------------ tìm kiếm
var UNIT = { kb: 1, mb: 1024, gb: GB, tb: GB * 1024 };
var AGE = { d: 1, w: 7, m: 30, y: 365 };
function toKb(num, unit) { return parseFloat(String(num).replace(',', '.')) * UNIT[(unit || 'mb').toLowerCase()]; }

function parseQuery(s) {
  var q = { text: [], not: [], size: [], delta: [], age: [], ext: [], re: [], err: '', nameTok: '', hl: [], active: false, hasDelta: false };
  s.trim().split(/\s+/).forEach(function (raw) {
    if (!raw) return;
    var m;
    if (raw.charAt(0) === '!' && raw.length > 1) q.not.push(raw.slice(1).toLowerCase().replace(/\\/g, '/'));
    else if ((m = /^(>=?|<=?)(\d+(?:[.,]\d+)?)(kb|mb|gb|tb)?$/i.exec(raw))) q.size.push([m[1].charAt(0), toKb(m[2], m[3])]);
    else if ((m = /^([+-])(\d+(?:[.,]\d+)?)(kb|mb|gb|tb)?$/i.exec(raw))) { q.delta.push([m[1], toKb(m[2], m[3])]); q.hasDelta = true; }
    else if ((m = /^(old|new):(\d+)([dwmy])?$/i.exec(raw))) q.age.push([m[1].toLowerCase(), +m[2] * AGE[(m[3] || 'd').toLowerCase()]]);
    else if ((m = /^ext:\.?(.+)$/i.exec(raw))) q.ext.push(m[1].toLowerCase());
    else if ((m = /^re:(.+)$/i.exec(raw))) { try { q.re.push(new RegExp(m[1], 'i')); } catch (e) { q.err = 'Biểu thức chính quy không hợp lệ: ' + m[1]; } }
    else q.text.push(raw.toLowerCase().replace(/\\/g, '/'));
  });
  for (var i = q.text.length - 1; i >= 0; i--) {
    if (q.text[i].indexOf('/') < 0) { q.nameTok = q.text[i]; q.text.splice(i, 1); break; }
  }
  q.hl = q.nameTok ? [q.nameTok] : [];
  q.active = !!(q.text.length || q.nameTok || q.not.length || q.size.length || q.delta.length || q.age.length || q.ext.length || q.re.length);
  return q;
}
function qTest(q, n) {
  var i, v;
  if (q.nameTok && n.nl.indexOf(q.nameTok) < 0) return false;
  for (i = 0; i < q.text.length; i++) if (n.lc.indexOf(q.text[i]) < 0) return false;
  for (i = 0; i < q.not.length; i++) if ((q.not[i].indexOf('/') >= 0 ? n.lc : n.nl).indexOf(q.not[i]) >= 0) return false;
  v = n.gone ? n.okb : n.kb;
  for (i = 0; i < q.size.length; i++) {
    if (q.size[i][0] === '>' ? !(v >= q.size[i][1]) : !(v <= q.size[i][1])) return false;
  }
  for (i = 0; i < q.delta.length; i++) {
    if (n.delta === null) return false;
    if (q.delta[i][0] === '+' ? !(n.delta >= q.delta[i][1]) : !(n.delta <= -q.delta[i][1])) return false;
  }
  for (i = 0; i < q.age.length; i++) {
    if (!n.newest) return false;
    var d = ageDays(n.newest);
    if (q.age[i][0] === 'old' ? !(d >= q.age[i][1]) : !(d <= q.age[i][1])) return false;
  }
  for (i = 0; i < q.ext.length; i++) if (!n.isFile || !endsWith(n.nl, '.' + q.ext[i])) return false;
  if (q.re.length) { var w = win(n.p); for (i = 0; i < q.re.length; i++) if (!q.re[i].test(w)) return false; }
  return true;
}
function endsWith(s, suf) { return s.length >= suf.length && s.lastIndexOf(suf) === s.length - suf.length; }

function highlight(text, toks) {
  if (!toks.length) return esc(text);
  var low = text.toLowerCase(), marks = [], i, j;
  toks.forEach(function (t) {
    if (!t) return;
    for (j = low.indexOf(t); j >= 0; j = low.indexOf(t, j + t.length)) marks.push([j, j + t.length]);
  });
  if (!marks.length) return esc(text);
  marks.sort(function (a, b) { return a[0] - b[0]; });
  var out = '', pos = 0;
  for (i = 0; i < marks.length; i++) {
    var s = Math.max(marks[i][0], pos), e = marks[i][1];
    if (e <= s) continue;
    out += esc(text.slice(pos, s)) + '<mark>' + esc(text.slice(s, e)) + '</mark>';
    pos = e;
  }
  return out + esc(text.slice(pos));
}

// ------------------------------------------------------------ trạng thái
var Q = parseQuery('');
var S = { tab: 'tree', minKb: 0, sort: 'size', dir: -1, changed: false, compact: true, showFiles: true,
  expanded: new Set(), collapsed: new Set(), sel: null, fsort: 'size', fdir: -1, fcap: 300, acap: 300 };
var rows = [], rowIdx = new Map(), visCount = 0;
var ROW = 28;

function changedMode() { return S.changed || Q.hasDelta; }
function filterActive() { return Q.active || S.changed; }

function sortVal(n, k) {
  switch (k) {
    case 'size': return n.kb;
    case 'name': return n.nl;
    case 'delta': return n.delta;
    case 'files': return n.isFile ? null : n.files;
    case 'mtime': return n.newest || null;
  }
  return null;
}
function cmpFor(k, dir) {
  return function (a, b) {
    var x = sortVal(a, k), y = sortVal(b, k);
    var xn = x === null || x === undefined, yn = y === null || y === undefined;
    if (xn || yn) { if (xn && yn) return a.nl < b.nl ? -1 : 1; return xn ? 1 : -1; }
    var c = k === 'name' ? (x < y ? -1 : x > y ? 1 : 0) : x - y;
    return c * dir || (a.nl < b.nl ? -1 : 1);
  };
}
function sortAll() {
  var f = cmpFor(S.sort, S.dir);
  all.forEach(function (n) { if (n.kids.length > 1) n.kids.sort(f); });
  tops.sort(f);
}

function visit(n) {
  var ok = !(n.isFile && !S.showFiles);
  if (ok && n.gone && !changedMode()) ok = false;
  if (ok && S.minKb > 0 && (n.gone ? n.okb : n.kb) < S.minKb) ok = false;
  var any = false;
  for (var i = 0; i < n.kids.length; i++) if (visit(n.kids[i])) any = true;
  n.anyKid = ok && any;
  n.hit = false;
  if (!ok) { n.vis = false; return false; }
  if (filterActive()) {
    var hit = true;
    if (S.changed) hit = n.delta !== null && Math.abs(n.delta) >= showKb;
    if (hit && Q.active) hit = qTest(Q, n);
    n.hit = hit;
    n.vis = hit || any;
  } else {
    n.vis = true;
  }
  if (n.vis) visCount++;
  return n.vis;
}
function isOpen(n) {
  if (!n.anyKid) return false;
  return filterActive() ? !S.collapsed.has(n) : S.expanded.has(n);
}
function dominant(cur, only) {
  if (changedMode() && cur.delta !== null && only.delta !== null) return Math.abs(only.delta) >= 0.9 * Math.abs(cur.delta);
  return only.kb >= 0.9 * cur.kb;
}
function emit(n, lvl) {
  var cur = n, label = n.name;
  if (S.compact) {
    for (;;) {
      if (cur === S.sel || cur.hit) break;
      var only = null, cnt = 0;
      for (var i = 0; i < cur.kids.length; i++) if (cur.kids[i].vis) { cnt++; only = cur.kids[i]; if (cnt > 1) break; }
      if (cnt !== 1 || only.isFile || !dominant(cur, only)) break;
      label += '\\' + only.name;
      cur = only;
    }
  }
  var base = n.parent ? n.parent.kb : (D.scannedKb || 1);
  rowIdx.set(cur, rows.length);
  rows.push({ n: cur, lvl: lvl, label: label, base: base });
  if (isOpen(cur)) for (var j = 0; j < cur.kids.length; j++) if (cur.kids[j].vis) emit(cur.kids[j], lvl + 1);
}
function buildRows() {
  rows = []; rowIdx = new Map(); visCount = 0;
  tops.forEach(visit);
  tops.forEach(function (t) { if (t.vis) emit(t, 0); });
}

// ------------------------------------------------------------ cây (cuộn ảo)
var vp, win_;
function rowHtml(i) {
  var r = rows[i], n = r.n, h = hintOf(n);
  var open = isOpen(n);
  var pct = r.base > 0 ? Math.min(100, n.kb * 100 / r.base) : 0;
  var cls = 'row' + (n === S.sel ? ' sel' : '') + (n.gone ? ' gone' : '');
  var tag = '';
  if (n.isNew) tag += '<span class="tag t-new" title="Chưa có ở lần quét trước">mới</span>';
  if (n.gone) tag += '<span class="tag t-gone" title="Đã xoá hoặc nhỏ hơn ngưỡng lưu">đã xoá</span>';
  if (h) tag += '<span class="tag lv-' + h.lv + '" title="' + esc(h.text) + '">' + LV[h.lv] + '</span>';
  var s = '<div class="' + cls + '" data-i="' + i + '">';
  s += '<div class="c-nm" style="padding-left:' + (r.lvl * 14) + 'px" title="' + esc(win(n.p)) + '">';
  s += '<span class="tg">' + (n.anyKid ? (open ? '▾' : '▸') : '') + '</span>';
  s += '<span class="ic">' + (n.isFile ? '📄' : '📁') + '</span>';
  s += '<span class="lbl">' + highlight(r.label, Q.hl) + '</span>' + tag + '</div>';
  s += '<div class="c-bar">' + (n.gone ? '' : '<span class="bar"><i style="width:' + pct.toFixed(1) + '%"></i></span><span class="pc">' + (pct >= 1 ? pct.toFixed(0) : '<1') + '%</span>') + '</div>';
  s += '<div class="c-sz">' + (n.gone ? '—' : esc(fmtKb(n.kb))) + '</div>';
  if (old) s += '<div class="c-d">' + dHtml(n.delta) + '</div>';
  s += '<div class="c-f">' + (n.isFile || !n.files ? '' : fmtN(n.files)) + '</div>';
  var st = n.newest && ageDays(n.newest) > 180 ? ' stale' : '';
  s += '<div class="c-m' + st + '" title="' + esc(fmtDate(n.newest)) + '">' + (n.newest ? esc(ago(n.newest)) : '') + '</div>';
  return s + '</div>';
}
function renderWindow() {
  var top = vp.scrollTop, h = vp.clientHeight || 600;
  var a = Math.max(0, Math.floor(top / ROW) - 6), b = Math.min(rows.length, Math.ceil((top + h) / ROW) + 6);
  var html = '';
  for (var i = a; i < b; i++) html += rowHtml(i);
  win_.innerHTML = html;
  win_.style.top = (a * ROW) + 'px';
}
function renderHead() {
  var cols = [['name', 'Tên', 'c-nm'], ['size', 'Chiếm', 'c-bar'], ['size', 'Dung lượng', 'c-sz']];
  if (old) cols.push(['delta', 'Thay đổi', 'c-d']);
  cols.push(['files', 'Số file', 'c-f'], ['mtime', 'Sửa gần nhất', 'c-m']);
  $('thead').innerHTML = cols.map(function (c, i) {
    var on = S.sort === c[0] && !(c[1] === 'Chiếm');
    return '<div class="' + c[2] + (on ? ' on' : '') + '" data-sort="' + c[0] + '">' + c[1] + (on ? (S.dir < 0 ? ' ▼' : ' ▲') : '') + '</div>';
  }).join('');
  $('treewrap').classList.toggle('nodelta', !old);
}
function updateInfo() {
  var tot = all.length;
  $('info').textContent = (filterActive() ? 'Khớp ' : 'Hiển thị ') + fmtN(visCount) + ' / ' + fmtN(tot) + ' mục';
  $('empty').hidden = rows.length > 0;
  $('sizer').style.height = (rows.length * ROW) + 'px';
}
function renderTree() {
  buildRows();
  renderHead();
  updateInfo();
  renderWindow();
  renderDetail();
}
function select(n, scroll) {
  S.sel = n;
  if (scroll && n) {
    var i = rowIdx.get(n);
    if (i !== undefined) {
      var y = i * ROW;
      if (y < vp.scrollTop) vp.scrollTop = y;
      else if (y + ROW > vp.scrollTop + vp.clientHeight) vp.scrollTop = y + ROW - vp.clientHeight;
    }
  }
  renderWindow();
  renderDetail();
}
function toggle(n) {
  if (!n.anyKid) return;
  var set = filterActive() ? S.collapsed : S.expanded;
  if (set.has(n)) set.delete(n); else set.add(n);
  var keepTop = vp.scrollTop;
  renderTree();
  vp.scrollTop = keepTop;
  renderWindow();
}
function reveal(n) {
  if (!n) return;
  Q = parseQuery('');
  $('q').value = '';
  S.changed = false; $('o-changed').checked = false;
  if (n.isFile && !S.showFiles) { S.showFiles = true; $('o-files').checked = true; }
  if (n.gone) { S.changed = true; $('o-changed').checked = true; }
  else if (S.minKb > n.kb) { S.minKb = 0; $('o-min').value = '0'; }
  S.collapsed.clear();
  for (var p = n.parent; p; p = p.parent) S.expanded.add(p);
  S.sel = n;
  showTab('tree');
  var i = rowIdx.get(n);
  if (i !== undefined) vp.scrollTop = Math.max(0, i * ROW - vp.clientHeight / 2);
  renderWindow();
}

// ------------------------------------------------------------ panel chi tiết
function copy(text, btn) {
  function done() { if (btn) { var t = btn.getAttribute('data-t') || btn.textContent; btn.setAttribute('data-t', t); btn.textContent = 'Đã chép ✓'; setTimeout(function () { btn.textContent = t; }, 1200); } }
  function fallback() {
    var ta = document.createElement('textarea');
    ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); done(); } catch (e) { window.prompt('Sao chép (Ctrl+C):', text); }
    document.body.removeChild(ta);
  }
  if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).then(done, fallback);
  else fallback();
}
function fileUnder(n) {
  var pre = n.lc + '/';
  return fileNodes.filter(function (f) { return !f.gone && f !== n && f.lc.indexOf(pre) === 0; }).sort(function (a, b) { return b.kb - a.kb; });
}
function renderDetail() {
  var el = $('detail'), n = S.sel;
  if (!n) { el.innerHTML = '<p class="mut">Chọn một dòng để xem chi tiết: đường dẫn, thành phần lớn nhất, file lớn bên trong và lệnh xoá.</p>'; return; }
  var h = hintOf(n), s = '';
  var chain = [];
  for (var p = n; p; p = p.parent) chain.unshift(p);
  s += '<div class="crumbs">' + chain.map(function (c) {
    return '<button class="link" data-go="' + esc(c.lc) + '">' + esc(c.name) + '</button>';
  }).join(' › ') + '</div>';
  s += '<h3>' + esc(win(n.p)) + '</h3>';
  var par = n.parent ? n.parent.kb : (D.scannedKb || 0);
  s += '<dl><dt>Dung lượng</dt><dd><b>' + (n.gone ? '—' : esc(fmtKb(n.kb))) + '</b></dd>';
  if (!n.gone && D.usedKb) s += '<dt>% ổ đĩa đã dùng</dt><dd>' + (n.kb * 100 / D.usedKb).toFixed(1) + '%</dd>';
  if (n.parent && !n.gone && par > 0) s += '<dt>% thư mục cha</dt><dd>' + (n.kb * 100 / par).toFixed(1) + '%</dd>';
  if (!n.isFile) s += '<dt>Số file</dt><dd>' + fmtN(n.files) + '</dd>';
  if (!n.isFile && !n.gone) {
    var listed = 0;
    n.kids.forEach(function (k) { if (!k.gone) listed += k.kb; });
    var rest = n.kb - listed;
    if (rest >= 1024 && rest >= 0.03 * n.kb) s += '<dt title="File lẻ và thư mục nhỏ hơn ngưỡng lưu, không liệt kê riêng">Phần còn lại</dt><dd>' + esc(fmtKb(rest)) + ' <span class="mut">(' + (rest * 100 / n.kb).toFixed(0) + '%)</span></dd>';
  }
  s += '<dt>' + (n.isFile ? 'Sửa lần cuối' : 'File mới nhất') + '</dt><dd>' + (n.newest ? esc(fmtDate(n.newest)) + ' (' + esc(ago(n.newest)) + ')' : '—') + '</dd>';
  if (old) {
    s += '<dt>So với ' + esc(old.date) + '</dt><dd>' + dHtml(n.delta) + (n.isNew ? ' (mới)' : '') + (n.okb >= 0 ? ' <span class="mut">(trước: ' + esc(fmtKb(n.okb)) + ')</span>' : '') + '</dd>';
  }
  s += '</dl>';
  if (h) s += '<p><span class="tag lv-' + h.lv + '">' + LV[h.lv] + '</span> ' + hintHtml(h.text) + '</p>';
  s += '<div class="acts"><button data-cp="' + esc(n.lc) + '">Sao chép đường dẫn</button>';
  var cmd = n.gone ? null : rmCmd(n);
  if (cmd && !(h && h.lv === 'k')) s += '<button data-rm="' + esc(n.lc) + '" title="' + esc(cmd) + '">Sao chép lệnh xoá</button>';
  s += '</div>';
  if (!n.isFile && n.kids.length) {
    var top = n.kids.filter(function (k) { return !k.gone; }).sort(function (a, b) { return b.kb - a.kb; }).slice(0, 8);
    if (top.length) {
      s += '<h4>Thành phần lớn nhất</h4>';
      top.forEach(function (k) {
        var w = n.kb > 0 ? Math.min(100, k.kb * 100 / n.kb) : 0;
        s += '<div class="kid"><button class="link nm" data-go="' + esc(k.lc) + '" title="' + esc(win(k.p)) + '">' + (k.isFile ? '📄 ' : '📁 ') + esc(k.name) + '</button><span class="mut" style="text-align:right">' + esc(fmtKb(k.kb)) + '</span><div class="bar2"><i style="width:' + w.toFixed(1) + '%"></i></div></div>';
      });
      var rest = n.kids.length - top.length;
      if (rest > 0) s += '<div class="mut">… và ' + rest + ' mục nhỏ hơn ngưỡng hiển thị</div>';
    }
    var fl = fileUnder(n).slice(0, 6);
    if (fl.length) {
      s += '<h4>File lớn bên trong</h4>';
      fl.forEach(function (f) {
        s += '<div class="kid"><button class="link nm" data-go="' + esc(f.lc) + '" title="' + esc(win(f.p)) + '">' + esc(win(f.p.slice(n.p.length + 1))) + '</button><span class="mut" style="text-align:right">' + esc(fmtKb(f.kb)) + '</span></div>';
      });
    }
  }
  el.innerHTML = s;
}

// ------------------------------------------------------------ tab: tổng quan
function chipsHtml() {
  var s = '<span><b>' + esc(fmtKb(D.freeKb)) + '</b> trống / ' + esc(fmtKb(D.totalKb)) + ' (' + esc(D.drive) + ')' + (old ? ' ' + dHtml(D.freeKb - old.freeKb, true) : '') + '</span>';
  s += '<span>đã dùng <b>' + esc(fmtKb(D.usedKb)) + '</b>' + (old ? ' ' + dHtml(D.usedKb - old.usedKb) : '') + '</span>';
  s += '<span>quét ' + esc(D.date) + ' (' + D.seconds + ' giây)' + (old ? ', so với ' + esc(old.date) : '') + '</span>';
  return s;
}
var DRIVE = D.drive.replace(/\\/g, '/').replace(/\/$/, '').toLowerCase();
function sameDrive(p) { return p.toLowerCase().indexOf(DRIVE) === 0; }
function renderComposition() {
  var segs = D.roots.map(function (r) { return nodes.get(r.toLowerCase()); })
    .filter(function (n) { return n && sameDrive(n.p) && n.kb > 0; })
    .sort(function (a, b) { return b.kb - a.kb; });
  var sum = 0; segs.forEach(function (n) { sum += n.kb; });
  var other = Math.max(0, D.usedKb - sum), free = D.freeKb, tot = D.totalKb || 1;
  var cols = ['--c0', '--c1', '--c2', '--c3', '--c4', '--c5', '--c6', '--c7', '--c8'];
  var bar = '', leg = '';
  segs.forEach(function (n, i) {
    var c = 'var(' + cols[Math.min(i, cols.length - 1)] + ')';
    bar += '<i style="width:' + (n.kb * 100 / tot).toFixed(2) + '%;background:' + c + '" data-go="' + esc(n.lc) + '" title="' + esc(win(n.p) + ' - ' + fmtKb(n.kb)) + '"></i>';
    leg += '<div><span class="sw" style="background:' + c + '"></span><button class="link" data-go="' + esc(n.lc) + '">' + esc(win(n.p)) + '</button> <span class="mut">' + esc(fmtKb(n.kb)) + '</span></div>';
  });
  bar += '<i style="width:' + (other * 100 / tot).toFixed(2) + '%;background:var(--cx);cursor:default" title="Không thấy trong vùng quét: ' + esc(fmtKb(other)) + '"></i>';
  leg += '<div><span class="sw" style="background:var(--cx)"></span>Không thấy trong vùng quét <span class="mut">' + esc(fmtKb(other)) + '</span></div>';
  leg += '<div><span class="sw" style="background:var(--line)"></span>Trống <span class="mut">' + esc(fmtKb(free)) + '</span></div>';
  return '<div class="comp" title="Toàn bộ ổ ' + esc(D.drive) + '">' + bar + '</div><div class="legend">' + leg + '</div>';
}
function hotspots(limit) {
  return all.filter(function (n) {
    if (n.isFile || n.gone || n.kb < 100 * 1024) return false;
    for (var i = 0; i < n.kids.length; i++) if (!n.kids[i].isFile && n.kids[i].kb >= 0.5 * n.kb) return false;
    return true;
  }).sort(function (a, b) { return b.kb - a.kb; }).slice(0, limit);
}
function pathBtn(n) { return '<button class="link" data-go="' + esc(n.lc) + '">' + esc(win(n.p)) + '</button>'; }
function renderOverview() {
  var s = '<h2>Tổng quan</h2><div class="cards">';
  s += '<div class="card"><div class="k">Dung lượng trống (' + esc(D.drive) + ')</div><div class="v">' + esc(fmtKb(D.freeKb)) + '</div><div class="s">/ ' + esc(fmtKb(D.totalKb)) + (old ? ' &middot; ' + dHtml(D.freeKb - old.freeKb, true) : '') + '</div></div>';
  s += '<div class="card"><div class="k">Đã dùng</div><div class="v">' + esc(fmtKb(D.usedKb)) + '</div><div class="s">' + (D.totalKb ? (D.usedKb * 100 / D.totalKb).toFixed(0) + '% ổ đĩa' : '') + (old ? ' &middot; ' + dHtml(D.usedKb - old.usedKb) : '') + '</div></div>';
  s += '<div class="card"><div class="k">Thấy được trong vùng quét</div><div class="v">' + esc(fmtKb(D.scannedKb)) + '</div><div class="s">' + fmtN(D.scanDirs) + ' thư mục, ' + fmtN(D.scanFiles) + ' file</div></div>';
  s += '<div class="card"><div class="k">Không thấy trong vùng quét</div><div class="v">' + esc(fmtKb(Math.max(0, D.usedKb - D.scannedKb))) + '</div><div class="s">Windows, restore point, thư mục không đọc được</div></div>';
  s += '</div>';
  if (D.freeKb < D.opts.warnFreeKb) s += '<div class="warn">Ổ đĩa chỉ còn ' + esc(fmtKb(D.freeKb)) + ' trống.</div>';
  if (old && (old.freeKb - D.freeKb) > D.opts.warnDropKb) s += '<div class="warn">Mất ' + esc(fmtKb(old.freeKb - D.freeKb)) + ' dung lượng trống kể từ ' + esc(old.date) + '.</div>';
  if (axAlert) s += '<div class="alert"><b>CÓ DẤU HIỆU axios bị cài mã độc.</b> <button data-tab="axios">Xem tab axios</button></div>';
  if (D.cleanHtml) s += '<div id="cleanbox">' + D.cleanHtml + '</div>';

  s += '<h2>Phân bổ ổ đĩa</h2>' + renderComposition();

  var hs = hotspots(15);
  if (hs.length) {
    s += '<h2>Điểm nóng dung lượng</h2><p class="mut">Thư mục lớn nhất mà dung lượng nằm ngay trong nó (không có thư mục con nào chiếm quá nửa).</p><table><thead><tr><th class="n">Dung lượng</th><th>Thư mục</th><th>Sửa gần nhất</th><th>Ghi chú</th></tr></thead><tbody>';
    hs.forEach(function (n) {
      var h = hintOf(n);
      s += '<tr><td class="n">' + esc(fmtKb(n.kb)) + '</td><td class="p">' + pathBtn(n) + '</td><td>' + esc(ago(n.newest)) + '</td><td>' + (h ? '<span class="tag lv-' + h.lv + '">' + LV[h.lv] + '</span> <span class="hint">' + hintHtml(h.text) + '</span>' : '') + '</td></tr>';
    });
    s += '</tbody></table>';
  }

  s += '<h2>Quét</h2><p class="mut">Quét lúc ' + esc(D.time.replace('T', ' ')) + ' trong ' + D.seconds + ' giây: ' + fmtN(D.scanDirs) + ' thư mục, ' + fmtN(D.scanFiles) + ' file. Lưu thư mục từ ' + esc(fmtKb(keepKb)) + ', file từ ' + esc(fmtKb(fileKb)) + ' (' + fmtN(D.files.length) + ' file). Kích thước là kích thước logic của file.</p>';
  s += '<p>Vùng quét: ' + D.roots.map(function (r) { return '<code>' + esc(win(r)) + '</code>'; }).join(' ') + '</p>';
  if (D.denied.length) {
    s += '<details class="note"><summary><b>' + fmtN(D.denied.length) + ' thư mục không đọc được</b> (thư mục hệ thống hoặc của người dùng khác; chạy PowerShell bằng quyền Administrator để đọc thêm)</summary><ul>' +
      D.denied.slice(0, 50).map(function (p) { return '<li><code>' + esc(win(p)) + '</code></li>'; }).join('') +
      (D.denied.length > 50 ? '<li class="mut">… và ' + (D.denied.length - 50) + ' thư mục khác</li>' : '') + '</ul></details>';
  }
  $('tab-overview').innerHTML = s;
}

// ------------------------------------------------------------ tab: thay đổi
function renderChanges() {
  var el = $('tab-changes');
  if (!old) { el.innerHTML = '<p class="mut">Lần quét đầu tiên, chưa có dữ liệu để so sánh. Từ lần sau (cùng -StateDir) sẽ có báo cáo thay đổi.</p>'; return; }
  var explained = 0;
  var seen = {};
  D.roots.concat(old.roots || []).forEach(function (r) {
    var k = r.toLowerCase();
    if (seen[k]) return;
    seen[k] = true;
    var n = nodes.get(k);
    if (n && sameDrive(n.p) && n.delta !== null) explained += n.delta;
  });
  var other = (D.usedKb - old.usedKb) - explained;
  var s = '<h2>Thay đổi so với ' + esc(old.date) + '</h2><div class="cards">';
  s += '<div class="card"><div class="k">Dung lượng trống</div><div class="v">' + dHtml(D.freeKb - old.freeKb, true) + '</div><div class="s">' + esc(fmtKb(old.freeKb)) + ' &rarr; ' + esc(fmtKb(D.freeKb)) + '</div></div>';
  s += '<div class="card"><div class="k">Đã dùng</div><div class="v">' + dHtml(D.usedKb - old.usedKb) + '</div><div class="s">' + esc(fmtKb(old.usedKb)) + ' &rarr; ' + esc(fmtKb(D.usedKb)) + '</div></div>';
  s += '<div class="card"><div class="k">Trong vùng quét</div><div class="v">' + dHtml(explained) + '</div></div>';
  s += '<div class="card"><div class="k">Không thấy trong vùng quét</div><div class="v">' + dHtml(other) + '</div><div class="s">restore point, thư mục không đọc được, ổ khác</div></div>';
  s += '</div>';
  s += '<p><button data-chg="1">Xem trong cây (chỉ thay đổi, sắp theo mức tăng)</button> <span class="mut">Chỉ tính thay đổi từ ' + esc(fmtKb(showKb)) + ' trở lên.</span></p>';

  var hot = all.filter(function (n) {
    if (n.delta === null || Math.abs(n.delta) < showKb) return false;
    if (Q.active && !qTest(Q, n)) return false;
    for (var i = 0; i < n.kids.length; i++) if (n.kids[i].delta !== null && Math.abs(n.kids[i].delta) >= showKb) return false;
    return true;
  });
  function table(list, title) {
    if (!list.length) return '';
    var t = '<h2>' + title + '</h2><table><thead><tr><th class="n">Thay đổi</th><th>Đường dẫn</th><th class="n">Trước</th><th class="n">Sau</th><th>Ghi chú</th></tr></thead><tbody>';
    list.forEach(function (n) {
      var h = hintOf(n);
      t += '<tr><td class="n">' + dHtml(n.delta) + '</td><td class="p">' + (n.isFile ? '📄 ' : '') + pathBtn(n) + '</td><td class="n">' + (n.okb >= 0 ? esc(fmtKb(n.okb)) : '—') + '</td><td class="n">' + (n.gone ? 'đã xoá' : esc(fmtKb(n.kb))) + '</td><td>' + (n.isNew ? '<span class="tag t-new">mới</span> ' : '') + (h ? '<span class="tag lv-' + h.lv + '">' + LV[h.lv] + '</span> <span class="hint">' + hintHtml(h.text) + '</span>' : '') + '</td></tr>';
    });
    return t + '</tbody></table>';
  }
  var grow = hot.filter(function (n) { return n.delta > 0; }).sort(function (a, b) { return b.delta - a.delta; });
  var shrink = hot.filter(function (n) { return n.delta < 0; }).sort(function (a, b) { return a.delta - b.delta; });
  s += table(grow.slice(0, 40), 'Điểm tăng cụ thể nhất' + (grow.length > 40 ? ' (40 / ' + grow.length + ')' : ''));
  s += table(shrink.slice(0, 20), 'Đã giảm' + (shrink.length > 20 ? ' (20 / ' + shrink.length + ')' : ''));
  if (!grow.length && !shrink.length) s += '<p class="mut">Không có thư mục hay file nào thay đổi đáng kể.</p>';
  if (!old.hasFiles) s += '<p class="mut">Snapshot cũ chưa lưu file lớn nên chưa so sánh được từng file.</p>';
  el.innerHTML = s;
}

// ------------------------------------------------------------ tab: file lớn
function fileCols() {
  var c = [['size', 'Dung lượng', 'n'], ['name', 'File', ''], [null, 'Thư mục', '']];
  c.push(['mtime', 'Sửa lần cuối', '']);
  if (old) c.push(['delta', 'Thay đổi', 'n']);
  return c;
}
function renderFiles() {
  var list = fileNodes.filter(function (n) { return (!n.gone || changedMode()) && qTest(Q, n); });
  var f = cmpFor(S.fsort, S.fdir);
  list.sort(f);
  var total = 0; list.forEach(function (n) { total += n.kb; });
  var s = '<h2>File lớn (từ ' + esc(fmtKb(fileKb)) + ')</h2><p class="mut">' + fmtN(list.length) + ' file' + (Q.active ? ' khớp bộ lọc' : '') + ', tổng ' + esc(fmtKb(total)) + '. Bấm tiêu đề cột để sắp xếp, bấm đường dẫn để mở trong cây.</p>';
  s += '<table><thead><tr>';
  fileCols().forEach(function (c) {
    var on = c[0] && S.fsort === c[0];
    s += '<th class="' + (c[0] ? 's ' : '') + c[2] + (on ? ' on' : '') + '"' + (c[0] ? ' data-fsort="' + c[0] + '"' : '') + '>' + c[1] + (on ? (S.fdir < 0 ? ' ▼' : ' ▲') : '') + '</th>';
  });
  s += '<th></th></tr></thead><tbody>';
  list.slice(0, S.fcap).forEach(function (n) {
    var i = n.p.lastIndexOf('/');
    var dir = i > 0 ? n.p.slice(0, i) : '';
    var h = hintOf(n);
    s += '<tr><td class="n"><b>' + (n.gone ? '—' : esc(fmtKb(n.kb))) + '</b></td><td class="p"><button class="link" data-go="' + esc(n.lc) + '">' + highlight(i >= 0 ? n.p.slice(i + 1) : n.p, Q.hl) + '</button>' + (n.isNew ? ' <span class="tag t-new">mới</span>' : '') + (n.gone ? ' <span class="tag t-gone">đã xoá</span>' : '') + (h ? ' <span class="tag lv-' + h.lv + '" title="' + esc(h.text) + '">' + LV[h.lv] + '</span>' : '') + '</td><td class="p mut">' + esc(win(dir)) + '</td><td title="' + esc(fmtDate(n.newest)) + '">' + (n.newest ? esc(ago(n.newest)) : '—') + '</td>' + (old ? '<td class="n">' + dHtml(n.delta) + '</td>' : '') + '<td><button data-cp="' + esc(n.lc) + '" title="Sao chép đường dẫn">Chép</button></td></tr>';
  });
  s += '</tbody></table>';
  if (list.length > S.fcap) s += '<div class="more">Còn ' + fmtN(list.length - S.fcap) + ' file nữa. <button data-fmore="1">Hiện thêm 500</button></div>';
  if (!list.length) s += '<p class="mut">Không có file nào khớp.</p>';
  $('tab-files').innerHTML = s;
}

// ------------------------------------------------------------ tab: loại file
function renderTypes() {
  var tot = 0; D.ext.forEach(function (e) { tot += e[1]; });
  var list = D.ext.filter(function (e) { return !Q.nameTok || (e[0] || '(không có đuôi)').toLowerCase().indexOf(Q.nameTok.replace(/^\./, '')) >= 0; });
  var max = list.length ? list[0][1] : 1;
  var s = '<h2>Theo loại file</h2><p class="mut">Tính trên toàn bộ file trong vùng quét (' + esc(fmtKb(tot)) + ' ở ' + fmtN(D.ext.length) + ' loại hàng đầu). Bấm một dòng để xem các file lớn có đuôi đó.</p>';
  s += '<table><thead><tr><th>Đuôi</th><th class="n">Dung lượng</th><th class="n">% vùng quét</th><th></th><th class="n">Số file</th></tr></thead><tbody>';
  list.slice(0, 120).forEach(function (e) {
    var ex = e[0].replace(/^\./, '');
    s += '<tr><td>' + (ex ? '<button class="link" data-q="ext:' + esc(ex) + '">.' + esc(ex) + '</button>' : '<span class="mut">(không có đuôi)</span>') + '</td><td class="n"><b>' + esc(fmtKb(e[1])) + '</b></td><td class="n">' + (tot ? (e[1] * 100 / tot).toFixed(1) : 0) + '%</td><td><span class="bar3"><i style="width:' + (e[1] * 100 / max).toFixed(1) + '%"></i></span></td><td class="n">' + fmtN(e[2]) + '</td></tr>';
  });
  s += '</tbody></table>';
  if (!list.length) s += '<p class="mut">Không có loại file nào khớp.</p>';
  $('tab-types').innerHTML = s;
}

// ------------------------------------------------------------ tab: gợi ý dọn
var grpItems = {};
function renderClean() {
  var groups = new Map(), freeable = 0;
  all.forEach(function (n) {
    if (n.gone || n.kb < 1024) return;
    var h = hintOf(n);
    if (!h) return;
    var ph = n.parent ? hintOf(n.parent) : null;
    if (ph && ph.idx === h.idx) return;
    if (Q.active && !qTest(Q, n)) return;
    var g = groups.get(h.idx);
    if (!g) { g = { h: h, items: [], kb: 0 }; groups.set(h.idx, g); }
    g.items.push(n); g.kb += n.kb;
  });
  // tổng "xoá được" không tính trùng: chỉ lấy nút ngoài cùng
  all.forEach(function (n) {
    if (n.gone) return;
    var h = hintOf(n);
    if (!h || h.lv !== 's') return;
    for (var p = n.parent; p; p = p.parent) { var ph = hintOf(p); if (ph && ph.lv === 's') return; }
    freeable += n.kb;
  });
  var order = { s: 0, r: 1, k: 2 };
  var list = Array.from(groups.values()).sort(function (a, b) { return order[a.h.lv] - order[b.h.lv] || b.kb - a.kb; });
  var s = '<h2>Gợi ý dọn dẹp</h2><p class="mut">Gom thư mục theo loại (dựa trên tên đường dẫn). <b>Xoá được</b>: cache/temp sẽ tự tạo lại. <b>Xem lại</b>: cần bạn quyết định. <b>Giữ</b>: hệ thống, không nên xoá tay. Các nhóm có thể chồng lấn nhau; ước tính tổng "xoá được" (không tính trùng): <b>' + esc(fmtKb(freeable)) + '</b>. Lệnh xoá chỉ được sao chép, không tự chạy.</p>';
  grpItems = {};
  list.forEach(function (g, gi) {
    var items = g.items.sort(function (a, b) { return b.kb - a.kb; });
    grpItems[gi] = items;
    s += '<details class="grp"' + (gi < 4 ? ' open' : '') + '><summary><span class="tag lv-' + g.h.lv + '">' + LV[g.h.lv] + '</span><b>' + esc(fmtKb(g.kb)) + '</b><span>' + hintHtml(g.h.text) + '</span><span class="mut">' + fmtN(items.length) + ' mục</span></summary><div class="body2">';
    s += '<table><tbody>';
    items.slice(0, 12).forEach(function (n) {
      var cmd = rmCmd(n);
      s += '<tr><td class="n"><b>' + esc(fmtKb(n.kb)) + '</b></td><td class="p">' + (n.isFile ? '📄 ' : '') + pathBtn(n) + '</td><td class="mut n">' + esc(ago(n.newest)) + '</td><td class="n">' + (cmd && g.h.lv !== 'k' ? '<button data-rm="' + esc(n.lc) + '" title="' + esc(cmd) + '">Chép lệnh xoá</button>' : '') + '</td></tr>';
    });
    s += '</tbody></table>';
    if (items.length > 12) s += '<div class="mut">… và ' + (items.length - 12) + ' mục nhỏ hơn.</div>';
    if (g.h.lv !== 'k') s += '<p><button data-grp="' + gi + '">Sao chép lệnh xoá cả nhóm (' + Math.min(items.length, 200) + ' mục lớn nhất)</button></p>';
    s += '</div></details>';
  });
  if (!list.length) s += '<p class="mut">Không có gợi ý nào' + (Q.active ? ' khớp bộ lọc' : '') + '.</p>';
  $('tab-clean').innerHTML = s;
}

// ------------------------------------------------------------ tab: axios
var AXORD = { bad: 0, old: 1, unk: 2, ok: 3 };
var AXLBL = { bad: 'BỊ CÀI MÃ ĐỘC', old: 'cần nâng', unk: 'không rõ', ok: 'đã vá' };
var AXCLS = { bad: 't-new', old: 'lv-r', unk: 'lv-k', ok: 'lv-s' };
function axMinText() { var m = AX.minSafe || {}; return (m['1'] || '?') + ' (nhánh 1.x) / ' + (m['0'] || '?') + ' (nhánh 0.x)'; }
function axLatestText() { return 'axios ' + (AX.latest['1'] || '?') + ' (nhánh 1.x) hoặc ' + (AX.latest['0'] || '?') + ' (nhánh 0.x)'; }
function axBanner() {
  if (axAlert) {
    var s = '<div class="alert"><b>CÓ DẤU HIỆU axios bị cài mã độc.</b> Xử lý như máy đã bị xâm nhập: cô lập máy khỏi mạng, xoá <code>node_modules\\plain-crypto-js</code>, gỡ <code>%PROGRAMDATA%\\wt.exe</code> và <code>system.bat</code>, xoá khoá Run <code>MicrosoftUpdate</code>, đổi toàn bộ token/mật khẩu từng dùng trên máy, rồi cài lại axios sạch (' + esc(axLatestText()) + ').<ul>';
    axRows.filter(function (r) { return r.st === 'bad'; }).slice(0, 20).forEach(function (r) {
      s += '<li>' + esc(win(r.path)) + (r.ver ? ' (axios ' + esc(r.ver) + ')' : ' (package độc plain-crypto-js)') + '</li>';
    });
    AX.ioc.forEach(function (i) { s += '<li>' + esc(i) + '</li>'; });
    return s + '</ul></div>';
  }
  return '<div class="okbox">Không thấy axios bản bị cài mã độc (' + AX.bad.map(esc).join(', ') + '), không thấy thư mục <code>plain-crypto-js</code> và không thấy dấu vết RAT trên máy này. Đây là kiểm tra tại thời điểm quét: mã độc tự xoá một phần dấu vết nên kết quả không chứng minh máy chưa từng cài. Hai bản độc chỉ tồn tại khoảng 3 giờ ngày 31/03/2026.</div>';
}
function axCmp(x, y) {
  if (AXORD[x.st] !== AXORD[y.st]) return AXORD[x.st] - AXORD[y.st];
  var a = verKey(x.ver), b = verKey(y.ver);
  if (a && b && verCmp(a, b)) return verCmp(a, b);
  return x.lc < y.lc ? -1 : 1;
}
// CSV: máy, phiên bản, trạng thái, đường dẫn tới axios, trực tiếp / lồng
function axCsvText() {
  function q(v) { return '"' + String(v).replace(/"/g, '""') + '"'; }
  var out = ['Máy,Phiên bản axios,Trạng thái,Đường dẫn tới axios,Trực tiếp / lồng'];
  axRows.slice().sort(axCmp).forEach(function (r) {
    out.push([q(D.machine || ''), q(r.ver || (r.kind === 'axios' ? '?' : 'plain-crypto-js')), q(AXLBL[r.st]), q(win(r.path)), q((r.nested ? 'lồng trong ' + win(r.host) : 'trực tiếp') + (r.removed ? ' (node_modules đã xoá lúc dọn)' : ''))].join(','));
  });
  return out.join('\r\n');
}
function axDownload() {
  var blob = new Blob(['\ufeff' + axCsvText()], { type: 'text/csv;charset=utf-8' });
  var a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = 'axios-' + (D.machine || 'may') + '-' + D.date + '.csv';
  document.body.appendChild(a); a.click(); document.body.removeChild(a);
}
function renderAxios() {
  var el = $('tab-axios');
  var all_ = axRows.filter(function (r) { return r.kind === 'axios'; });
  var s = '<h2>axios - máy ' + esc(D.machine || '?') + '</h2>' + axBanner();
  if (!all_.length && !axBadCount) {
    el.innerHTML = s + '<p class="mut">Không thấy axios nào trong các vùng quét' + (AX.drives.length ? ' (gồm ổ ' + esc(AX.drives.join(', ')) + ')' : '') + '.</p>';
    return;
  }
  var projs = {}, old_ = 0, zero = 0, byVer = {};
  all_.forEach(function (r) {
    projs[r.proj.toLowerCase()] = 1;
    if (r.st === 'old') old_++;
    var v = verKey(r.ver); if (v && v[0] === 0) zero++;
    byVer[r.ver] = (byVer[r.ver] || 0) + 1;
  });
  s += '<div class="cards">' +
    '<div class="card"><div class="k">Bản axios tìm thấy</div><div class="v">' + fmtN(all_.length) + '</div><div class="s">ở ' + fmtN(Object.keys(projs).length) + ' vị trí project</div></div>' +
    '<div class="card"><div class="k">Cần nâng</div><div class="v">' + fmtN(old_) + '</div><div class="s">thấp hơn ' + esc(axMinText()) + ' (mức đã vá các lỗi công bố đến 28/11/2026)</div></div>' +
    '<div class="card"><div class="k">Nhánh 0.x</div><div class="v">' + fmtN(zero) + '</div><div class="s">nâng lên 1.x là bản major, có thay đổi phá vỡ</div></div>' +
    '<div class="card"><div class="k">Bản bị cài mã độc</div><div class="v">' + fmtN(axBadCount) + '</div><div class="s">1.14.1 / 0.30.4 / plain-crypto-js</div></div></div>';
  s += '<p class="mut">Vùng tìm: ' + D.roots.filter(function (r) { return !/\.sys$/i.test(r); }).map(function (r) { return '<code>' + esc(win(r)) + '</code>'; }).join(' ') + (AX.drives.length ? ' và cả các ổ <code>' + esc(AX.drives.join(' ')) + '</code>' : '') + '</p>';

  var vers = Object.keys(byVer).sort(function (x, y) { var a = verKey(x), b = verKey(y); return a && b ? verCmp(a, b) : 0; });
  s += '<h2>Theo phiên bản</h2><table><thead><tr><th>Phiên bản</th><th class="n">Số bản</th><th>Trạng thái</th></tr></thead><tbody>';
  vers.forEach(function (v) { var st = axStatus('axios', v); s += '<tr><td><code>' + esc(v || '?') + '</code></td><td class="n">' + fmtN(byVer[v]) + '</td><td><span class="tag ' + AXCLS[st] + '">' + AXLBL[st] + '</span></td></tr>'; });
  s += '</tbody></table>';

  var list = axRows.filter(function (r) {
    for (var i = 0; i < Q.text.length; i++) if (r.lc.indexOf(Q.text[i]) < 0) return false;
    return !Q.nameTok || r.lc.indexOf(Q.nameTok) >= 0;
  }).sort(axCmp);
  s += '<h2>Từng bản (' + fmtN(list.length) + (Q.active ? ', theo bộ lọc' : '') + ')</h2><p><button data-axdl="1">Tải CSV (máy, phiên bản, trạng thái, đường dẫn)</button> <button data-axcsv="1">Sao chép CSV</button></p>';
  s += '<table><thead><tr><th>Trạng thái</th><th>Phiên bản</th><th>Đường dẫn tới axios</th></tr></thead><tbody>';
  list.slice(0, S.acap).forEach(function (r) {
    s += '<tr><td><span class="tag ' + AXCLS[r.st] + '">' + AXLBL[r.st] + '</span></td><td><code>' + esc(r.ver || (r.kind === 'axios' ? '?' : 'plain-crypto-js')) + '</code></td><td class="p">' + esc(win(r.path)) +
      (r.kind !== 'axios' ? ' <span class="hint">(thư mục package độc)</span>' : r.nested ? ' <span class="hint">lồng trong ' + esc(win(r.host)) + ' (cần overrides hoặc nâng package cha)</span>' : '') + (r.removed ? ' <span class="hint">(node_modules đã bị xoá lúc dọn; thông tin đọc trước khi xoá)</span>' : '') + '</td></tr>';
  });
  s += '</tbody></table>';
  if (list.length > S.acap) s += '<div class="more">Còn ' + fmtN(list.length - S.acap) + ' dòng nữa. <button data-axmore="1">Hiện thêm 500</button></div>';
  s += '<h2>Cách xử lý</h2><ul>' +
    '<li>Nâng lên bản mới nhất trong repo rồi commit, đừng sửa tay từng máy: <code>npm install axios@' + esc(AX.latest['1'] || 'latest') + ' --save-exact</code> (nhánh 0.x: <code>axios@' + esc(AX.latest['0'] || 'latest') + '</code>). Cùng một repo thường được clone trên nhiều máy.</li>' +
    '<li>Bản lồng trong package khác: thêm <code>"overrides": { "axios": "' + esc(AX.latest['1'] || '') + '" }</code> vào package.json của project, hoặc nâng package cha.</li>' +
    '<li>Phòng lần sau: pin chính xác phiên bản (không dùng <code>^</code>), cài bằng <code>npm ci --ignore-scripts</code> và giữ lockfile trong git.</li></ul>';
  el.innerHTML = s;
}

// ------------------------------------------------------------ tab, tìm kiếm, sự kiện
var TABS = [['overview', 'Tổng quan', renderOverview], ['tree', 'Cây thư mục', renderTree]];
if (old) TABS.push(['changes', 'Thay đổi', renderChanges]);
TABS.push(['files', 'File lớn', renderFiles], ['types', 'Loại file', renderTypes], ['clean', 'Gợi ý dọn', renderClean], ['axios', 'axios' + (axAlert ? ' \u26A0' : ''), renderAxios]);

function renderTabs() {
  $('tabs').innerHTML = TABS.map(function (t) {
    return '<button data-tab="' + t[0] + '" class="' + (t[0] === S.tab ? 'on' : '') + '">' + t[1] + '</button>';
  }).join('');
}
function showTab(name) {
  S.tab = name;
  TABS.forEach(function (t) { $('tab-' + t[0]).hidden = t[0] !== name; });
  renderTabs();
  TABS.forEach(function (t) { if (t[0] === name) t[2](); });
}
function refresh() {
  $('qerr').hidden = !Q.err;
  $('qerr').textContent = Q.err;
  if (S.tab === 'overview' && Q.active) { showTab('tree'); return; }
  var keep = S.tab === 'tree' ? vp.scrollTop : 0;
  TABS.forEach(function (t) { if (t[0] === S.tab) t[2](); });
  if (S.tab === 'tree') { vp.scrollTop = keep > rows.length * ROW ? 0 : keep; renderWindow(); }
}
function setQuery(text) {
  $('q').value = text;
  Q = parseQuery(text);
  S.collapsed.clear();
  refresh();
}

// Mở sẵn theo thứ tự dung lượng nhưng giữ màn hình đầu gọn: bỏ qua nhánh có quá nhiều thư mục con.
function autoExpand() {
  var budget = 40, count = tops.length, cand = tops.slice(), pops = 0;
  while (cand.length && count < budget && pops++ < 500) {
    var bi = 0;
    for (var i = 1; i < cand.length; i++) if (cand[i].kb > cand[bi].kb) bi = i;
    var n = cand.splice(bi, 1)[0];
    if (n.isFile || !n.kids.length || n.kb < 0.01 * (D.scannedKb || 1)) continue;
    if (count + n.kids.length > budget) continue;
    S.expanded.add(n);
    count += n.kids.length;
    n.kids.forEach(function (k) { cand.push(k); });
  }
}

function init() {
  D.scannedKb = 0;
  D.roots.forEach(function (r) { var n = nodes.get(r.toLowerCase()); if (n && sameDrive(n.p)) D.scannedKb += n.kb; });
  document.title = D.title;
  $('h1').textContent = D.title;
  $('chips').innerHTML = chipsHtml();
  vp = $('vp'); win_ = $('win');
  $('o-changed-l').hidden = !old;
  sortAll();
  autoExpand();

  var timer = null;
  $('q').addEventListener('input', function () {
    clearTimeout(timer);
    var v = this.value;
    timer = setTimeout(function () { Q = parseQuery(v); S.collapsed.clear(); refresh(); }, 140);
  });
  $('q').addEventListener('keydown', function (e) { if (e.key === 'Escape') { setQuery(''); this.blur(); } });
  $('qh').addEventListener('click', function () { $('qhelp').hidden = !$('qhelp').hidden; });
  document.addEventListener('keydown', function (e) {
    if (e.key === '/' && !/^(INPUT|TEXTAREA|SELECT)$/.test((e.target.tagName || ''))) { e.preventDefault(); $('q').focus(); $('q').select(); }
  });

  $('o-min').addEventListener('change', function () { S.minKb = +this.value; refresh(); });
  $('o-compact').addEventListener('change', function () { S.compact = this.checked; refresh(); });
  $('o-files').addEventListener('change', function () { S.showFiles = this.checked; refresh(); });
  $('o-changed').addEventListener('change', function () {
    S.changed = this.checked; S.collapsed.clear();
    if (S.changed && S.sort === 'size' && old) { S.sort = 'delta'; S.dir = -1; sortAll(); }
    refresh();
  });
  $('b-1').addEventListener('click', function () { rows.forEach(function (r) { if (r.n.anyKid) { if (filterActive()) S.collapsed.delete(r.n); else S.expanded.add(r.n); } }); refresh(); });
  $('b-big').addEventListener('click', function () { all.forEach(function (n) { if (n.kb >= GB && n.kids.length) S.expanded.add(n); }); S.collapsed.clear(); refresh(); });
  $('b-all').addEventListener('click', function () { all.forEach(function (n) { if (n.kids.length) S.expanded.add(n); }); S.collapsed.clear(); refresh(); });
  $('b-none').addEventListener('click', function () {
    S.expanded.clear();
    if (filterActive()) all.forEach(function (n) { if (n.anyKid) S.collapsed.add(n); });
    refresh();
  });

  vp.addEventListener('scroll', function () { renderWindow(); });
  window.addEventListener('resize', function () { if (S.tab === 'tree') renderWindow(); });
  vp.addEventListener('click', function (e) {
    var row = e.target.closest('.row');
    if (!row) return;
    var r = rows[+row.getAttribute('data-i')];
    if (!r) return;
    if (e.target.closest('.tg')) { toggle(r.n); return; }
    select(r.n);
  });
  vp.addEventListener('dblclick', function (e) {
    var row = e.target.closest('.row');
    if (row && rows[+row.getAttribute('data-i')]) toggle(rows[+row.getAttribute('data-i')].n);
  });
  vp.addEventListener('keydown', function (e) {
    if (!rows.length) return;
    var i = S.sel && rowIdx.has(S.sel) ? rowIdx.get(S.sel) : -1;
    var page = Math.max(1, Math.floor(vp.clientHeight / ROW) - 1);
    switch (e.key) {
      case 'ArrowDown': i = Math.min(rows.length - 1, i + 1); break;
      case 'ArrowUp': i = Math.max(0, i - 1); break;
      case 'PageDown': i = Math.min(rows.length - 1, Math.max(0, i) + page); break;
      case 'PageUp': i = Math.max(0, i - page); break;
      case 'Home': i = 0; break;
      case 'End': i = rows.length - 1; break;
      case 'ArrowRight':
        if (S.sel && S.sel.anyKid && !isOpen(S.sel)) { e.preventDefault(); toggle(S.sel); return; }
        i = Math.min(rows.length - 1, i + 1); break;
      case 'ArrowLeft':
        if (S.sel && isOpen(S.sel)) { e.preventDefault(); toggle(S.sel); return; }
        var p = S.sel ? S.sel.parent : null;
        while (p && !rowIdx.has(p)) p = p.parent;
        if (p) i = rowIdx.get(p);
        break;
      case 'Enter': if (S.sel) { e.preventDefault(); toggle(S.sel); } return;
      default: return;
    }
    e.preventDefault();
    if (i >= 0) select(rows[i].n, true);
  });
  $('thead').addEventListener('click', function (e) {
    var h = e.target.closest('[data-sort]');
    if (!h) return;
    var k = h.getAttribute('data-sort');
    if (S.sort === k) S.dir = -S.dir; else { S.sort = k; S.dir = k === 'name' ? 1 : -1; }
    sortAll(); refresh();
  });

  document.addEventListener('click', function (e) {
    var t = e.target.closest('[data-go],[data-cp],[data-rm],[data-grp],[data-tab],[data-q],[data-fsort],[data-fmore],[data-chg],[data-axcsv],[data-axdl],[data-axmore]');
    if (!t) return;
    if (t.hasAttribute('data-go')) {
      reveal(nodes.get(t.getAttribute('data-go')));
    } else if (t.hasAttribute('data-cp')) {
      var n = nodes.get(t.getAttribute('data-cp')); if (n) copy(win(n.p), t);
    } else if (t.hasAttribute('data-rm')) {
      var m = nodes.get(t.getAttribute('data-rm')); var c = m && rmCmd(m);
      if (c) copy(c, t); else window.alert('Đường dẫn có dấu nháy đặc biệt, hãy xoá bằng File Explorer.');
    } else if (t.hasAttribute('data-grp')) {
      var items = (grpItems[t.getAttribute('data-grp')] || []).slice(0, 200);
      var lines = items.map(rmCmd).filter(Boolean);
      copy(lines.join('\r\n'), t);
    } else if (t.hasAttribute('data-tab')) {
      showTab(t.getAttribute('data-tab'));
    } else if (t.hasAttribute('data-q')) {
      Q = parseQuery(t.getAttribute('data-q')); $('q').value = t.getAttribute('data-q');
      S.fsort = 'size'; S.fdir = -1; showTab('files');
    } else if (t.hasAttribute('data-fsort')) {
      var k = t.getAttribute('data-fsort');
      if (S.fsort === k) S.fdir = -S.fdir; else { S.fsort = k; S.fdir = k === 'name' ? 1 : -1; }
      renderFiles();
    } else if (t.hasAttribute('data-axcsv')) {
      copy(axCsvText(), t);
    } else if (t.hasAttribute('data-axdl')) {
      axDownload();
    } else if (t.hasAttribute('data-axmore')) {
      S.acap += 500; renderAxios();
    } else if (t.hasAttribute('data-fmore')) {
      S.fcap += 500; renderFiles();
    } else if (t.hasAttribute('data-chg')) {
      S.changed = true; $('o-changed').checked = true; S.sort = 'delta'; S.dir = -1; sortAll(); S.collapsed.clear(); showTab('tree');
    }
  });
  renderTabs();
  var start = (D.cleanHtml || axAlert) ? 'overview' : 'tree';
  showTab(start);
  if (start === 'tree') { var first = rows.length ? rows[0].n : null; if (first) select(first); }
}
init();
})();
</script>
</body>
</html>
'@

function Build-Report($new, $old, $cr) {
    $machineName = $env:COMPUTERNAME
    if (-not $machineName) { $machineName = 'máy' }
    $title = 'Báo cáo ổ đĩa - ' + $machineName + ' - ' + $new.Date
    if ($old) { $title += ' (so với ' + $old.Date + ')' }
    $epoch = New-Object -TypeName DateTime -ArgumentList 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
    $sec = [long][math]::Floor(($new.Started.ToUniversalTime() - $epoch).TotalSeconds)

    $dirRows = New-Object 'System.Collections.Generic.List[string]'
    foreach ($kv in $new.Dirs.GetEnumerator()) {
        $v = $kv.Value
        $o = -1
        if ($old -and $old.Dirs.ContainsKey($kv.Key)) { $o = $old.Dirs[$kv.Key][0] }
        $dirRows.Add('[' + (ConvertTo-JsPath $kv.Key) + ',' + $v[0] + ',' + $v[1] + ',' + $v[2] + ',' + $o + ']')
    }
    $fileRows = New-Object 'System.Collections.Generic.List[string]'
    foreach ($kv in $new.Files.GetEnumerator()) {
        $o = -1
        if ($old -and $old.Files.ContainsKey($kv.Key)) { $o = $old.Files[$kv.Key][0] }
        $fileRows.Add('[' + (ConvertTo-JsPath $kv.Key) + ',' + $kv.Value[0] + ',' + $kv.Value[1] + ',' + $o + ']')
    }
    # có ở snapshot cũ mà không còn ở lần này (đã xoá hoặc nhỏ hơn ngưỡng lưu); chỉ xét trong các vùng quét lần này
    if ($old) {
        $scanRoots = [string[]]@($new.Roots)
        foreach ($kv in $old.Dirs.GetEnumerator()) {
            if ($new.Dirs.ContainsKey($kv.Key)) { continue }
            if (-not (Test-UnderRoot $kv.Key $scanRoots)) { continue }
            $dirRows.Add('[' + (ConvertTo-JsPath $kv.Key) + ',-1,0,0,' + $kv.Value[0] + ']')
        }
        if ($old.HasFiles) {
            foreach ($kv in $old.Files.GetEnumerator()) {
                if ($new.Files.ContainsKey($kv.Key)) { continue }
                if (-not (Test-UnderRoot $kv.Key $scanRoots)) { continue }
                $fileRows.Add('[' + (ConvertTo-JsPath $kv.Key) + ',-1,0,' + $kv.Value[0] + ']')
            }
        }
    }
    $extRows = New-Object 'System.Collections.Generic.List[string]'
    foreach ($e in $new.Exts) {
        $extRows.Add('[' + (ConvertTo-JsStr $e[0]) + ',' + $e[1] + ',' + $e[2] + ']')
    }
    $hintRows = New-Object 'System.Collections.Generic.List[string]'
    foreach ($h in $Hints) {
        $hintRows.Add('[' + (ConvertTo-JsStr $h[0]) + ',' + (ConvertTo-JsStr $h[1]) + ',' + (ConvertTo-JsStr $h[2]) + ']')
    }

    $J = New-Object 'System.Collections.Generic.List[string]'
    $J.Add('"v":2')
    $J.Add('"title":' + (ConvertTo-JsStr $title))
    $J.Add('"machine":' + (ConvertTo-JsStr $machineName))
    $J.Add('"date":' + (ConvertTo-JsStr $new.Date))
    $J.Add('"time":' + (ConvertTo-JsStr $new.Time))
    $J.Add('"sec":' + $sec)
    $J.Add('"seconds":' + $new.Seconds)
    $J.Add('"drive":' + (ConvertTo-JsStr $new.Drive))
    $J.Add('"totalKb":' + $new.TotalKb)
    $J.Add('"freeKb":' + $new.FreeKb)
    $J.Add('"usedKb":' + $new.UsedKb)
    $J.Add('"scanDirs":' + $new.ScanDirs)
    $J.Add('"scanFiles":' + $new.ScanFiles)
    $J.Add('"roots":[' + ((@($new.Roots) | ForEach-Object { ConvertTo-JsPath $_ }) -join ',') + ']')
    $J.Add('"fileRoots":[' + ((@($new.FileRoots) | ForEach-Object { ConvertTo-JsPath $_ }) -join ',') + ']')
    $J.Add('"denied":[' + ((@($new.Denied) | ForEach-Object { ConvertTo-JsPath $_ }) -join ',') + ']')
    $J.Add('"opts":{"keepMinKb":' + $new.KeepMinKb + ',"fileMinKb":' + $new.FileMinKb + ',"showMinKb":' + $ShowMinKb + ',"warnFreeKb":' + ($WarnFreeGb * 1024 * 1024) + ',"warnDropKb":' + ($WarnDropGb * 1024 * 1024) + '}')
    if ($old) {
        $hasFiles = 'false'
        if ($old.HasFiles) { $hasFiles = 'true' }
        $J.Add('"old":{"date":' + (ConvertTo-JsStr $old.Date) + ',"time":' + (ConvertTo-JsStr ([string]$old.Time)) + ',"freeKb":' + $old.FreeKb + ',"usedKb":' + $old.UsedKb + ',"keepMinKb":' + $old.KeepMinKb + ',"fileMinKb":' + $old.FileMinKb + ',"hasFiles":' + $hasFiles + ',"roots":[' + ((@($old.Roots) | ForEach-Object { ConvertTo-JsPath $_ }) -join ',') + ']}')
    } else {
        $J.Add('"old":null')
    }
    $J.Add('"dirs":[' + ($dirRows -join ',') + ']')
    $J.Add('"files":[' + ($fileRows -join ',') + ']')
    $pkRows = New-Object 'System.Collections.Generic.List[string]'
    foreach ($pk in $new.Packages) {
        $removedMark = ''
        if ($pk.Count -gt 3) { $removedMark = ',' + (ConvertTo-JsStr $pk[3]) }
        $pkRows.Add('[' + (ConvertTo-JsStr $pk[0]) + ',' + (ConvertTo-JsPath $pk[1]) + ',' + (ConvertTo-JsStr $pk[2]) + $removedMark + ']')
    }
    $J.Add('"axios":{"items":[' + ($pkRows -join ',') + '],"ioc":[' + ((@($new.AxiosIoc) | ForEach-Object { ConvertTo-JsStr $_ }) -join ',') + '],"drives":[' + ((@($new.PkgDrives) | ForEach-Object { ConvertTo-JsStr $_ }) -join ',') + '],"bad":[' + ((@($AxiosBad) | ForEach-Object { ConvertTo-JsStr $_ }) -join ',') + '],"latest":{"1":' + (ConvertTo-JsStr $AxiosLatest['1']) + ',"0":' + (ConvertTo-JsStr $AxiosLatest['0']) + '},"minSafe":{"1":' + (ConvertTo-JsStr $AxiosMinSafe['1']) + ',"0":' + (ConvertTo-JsStr $AxiosMinSafe['0']) + '}}')
    $J.Add('"ext":[' + ($extRows -join ',') + ']')
    $J.Add('"hints":[' + ($hintRows -join ',') + ']')
    if ($cr) {
        $cb = New-Object 'System.Collections.Generic.List[string]'
        Add-CleanHtml $cb $cr
        $J.Add('"cleanHtml":' + (ConvertTo-JsStr ($cb -join "`n")))
    } else {
        $J.Add('"cleanHtml":null')
    }

    $json = '{' + ($J -join ',') + '}'
    return $HtmlApp.Replace('__TITLE__', (Get-Html $title)).Replace('__DATA__', $json)
}

# ---------------------------------------------------------------- dọn dẹp (chỉ chạy khi có -Clean)
# Default = $true: có trong -Clean mặc định. Mục khác phải gọi tên trong -CleanItems (hoặc 'all').
$CleanCatalog = @(
    @{ Key = 'temp';          Default = $true;  Admin = $false; Name = 'Temp của user (file cũ hơn 1 ngày)' },
    @{ Key = 'npm';           Default = $true;  Admin = $false; Name = 'Cache npm' },
    @{ Key = 'chrome-model';  Default = $true;  Admin = $false; Name = 'Model AI on-device của Chrome' },
    @{ Key = 'firefox-cache'; Default = $true;  Admin = $false; Name = 'Cache Firefox' },
    @{ Key = 'wu';            Default = $true;  Admin = $true;  Name = 'Cache Windows Update' },
    @{ Key = 'devcache';      Default = $false; Admin = $false; Name = 'Cache công cụ test/build (Selenium, Puppeteer, Cypress, node-gyp)' },
    @{ Key = 'build-cache';   Default = $false; Admin = $false; Name = 'Cache build (Maven, NuGet, Gradle) - tải lại khi build' },
    @{ Key = 'recycle-bin';   Default = $false; Admin = $true;  Name = 'Thùng rác (mọi ổ cố định)' },
    @{ Key = 'browser-cache'; Default = $false; Admin = $false; Name = 'Cache Edge/Chrome/WebView (Cache, Code Cache, GPUCache)' },
    @{ Key = 'windows-logs';  Default = $false; Admin = $true;  Name = 'Log cũ của Windows và dịch vụ (Windows, MongoDB, SQL Server)' },
    @{ Key = 'google-updater'; Default = $false; Admin = $true; Name = 'Cache cập nhật Google (crx_cache)' },
    @{ Key = 'hibernate';     Default = $false; Admin = $true;  Name = 'Tắt Hibernate (xoá hiberfil.sys)' },
    # dữ liệu người dùng (không phải cache): chỉ chạy khi gọi tên, không nằm trong 'all', chỉ xoá thứ cũ hơn -OlderThanDays
    @{ Key = 'zap-sessions';  Default = $false; Admin = $false; Explicit = $true; Name = 'Session OWASP ZAP cũ' },
    @{ Key = 'screamingfrog'; Default = $false; Admin = $false; Explicit = $true; Name = 'Dữ liệu crawl Screaming Frog cũ' },
    @{ Key = 'node-modules-old'; Default = $false; Admin = $false; Explicit = $true; Name = 'node_modules của project cũ (cài lại được bằng npm ci)' },
    @{ Key = 'node-modules-axios'; Default = $false; Admin = $false; Explicit = $true; Name = 'node_modules có axios (chỉ máy hostname không chứa cullat)' },
    @{ Key = 'cullat-repos'; Default = $false; Admin = $false; Explicit = $true; Name = 'Repo cũ trên máy cullat (git sạch, đã push)' }
)

# Mục 'cullat-repos': chỉ chạy trên máy hostname chứa "cullat", ở thư mục %USERPROFILE%\projects (theo kiểm kê axios 2026-12-09).
# Các repo này bị xoá CẢ thư mục, nhưng chỉ khi git sạch và đã push (xem Get-RepoBlocker); repo nào không đạt thì bỏ qua.
$CullatRepos = @(
    'gravity-asana-clone-02-2022',
    'gravity-banners-checker-10-2023',
    'gravity-comapre-dom-09-2024',
    'gravity-compare-mapping-screenshot-09-2024',
    'gravity-crawl-confluence-03-2024',
    'gravity-honda-calculator-10-2023',
    'gravity-jenkins-automation-check-ada-10-2023',
    'gravity-jenkins-automation-check-console-04-2022',
    'gravity-jenkins-automation-check-google-indexed-v2-10-2023',
    'gravity-jenkins-automation-compare-headers-10-2023',
    'gravity-jenkins-automation-frontend-checklist-v2-10-2023',
    'gravity-jenkins-automation-functionalities-check-v2-10-2023',
    'gravity-jenkins-automation-links-check-v2-10-2023',
    'gravity-jenkins-automation-performance-check-v2-10-2023',
    'gravity-jenkins-automation-redirect-check-v2-10-2023',
    'gravity-jenkins-automation-screenshot-v2-10-2023',
    'gravity-jenkins-automation-sitemap-check-urls-v2-10-2023',
    'gravity-jenkins-automation-spell-check-v2-10-2023',
    'gravity-maintain-tool-06-2024',
    'gravity-master-report-03-2022',
    'gravity-monitor-duty-02-2024',
    'gravity-projects-creation-10-2023',
    'gravity-wp-elementor-starter-11-2023',
    'honda-3d-verify-07-2024',
    'honda-redesign-events-verify-07-2024'
)
# Riêng repo này chỉ xoá các thư mục node_modules, giữ nguyên source.
$CullatNodeModulesOnly = @('gravity-cullat-10-2023')
# Trong $CullatRepos, các repo này bị xoá cả khi git báo có thay đổi/file chưa commit (người dùng quyết định, 2026-12-09: bị bỏ qua trên mọi máy cullat).
# Vẫn bị chặn nếu có stash, commit/tag chưa push, repo git lồng, git lỗi. Các thay đổi chưa commit được ghi vào report trước khi xoá.
$CullatForceRepos = @(
    'gravity-jenkins-automation-check-ada-10-2023',
    'gravity-jenkins-automation-compare-headers-10-2023',
    'gravity-jenkins-automation-functionalities-check-v2-10-2023',
    'gravity-jenkins-automation-performance-check-v2-10-2023',
    'gravity-jenkins-automation-screenshot-v2-10-2023',
    'gravity-jenkins-automation-spell-check-v2-10-2023',
    'gravity-monitor-duty-02-2024'
)

function Test-Admin {
    try {
        return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-FreeKb([string]$drive) {
    $di = New-Object -TypeName System.IO.DriveInfo -ArgumentList $drive
    return [long][math]::Floor($di.AvailableFreeSpace / 1024)
}

function Resolve-CleanKeys([string[]]$names) {
    $all = @($CleanCatalog | ForEach-Object { $_.Key })
    if (-not $names -or $names.Count -eq 0) {
        return @($CleanCatalog | Where-Object { $_.Default } | ForEach-Object { $_.Key })
    }
    if ($names -contains 'all') { return @($CleanCatalog | Where-Object { -not $_.Explicit } | ForEach-Object { $_.Key }) }
    foreach ($n in $names) {
        if ($all -notcontains $n) { throw ('-CleanItems không có mục "' + $n + '". Các mục: ' + ($all -join ', ') + ', all') }
    }
    return @($names)
}

# thư mục mà mục đó dọn NỘI DUNG (chính thư mục được giữ lại)
function Get-CleanTargets([string]$key) {
    $local = $env:LOCALAPPDATA
    switch ($key) {
        'temp'          { return @($env:TEMP) }
        'npm'           { return @("$local\npm-cache\_cacache") }
        'chrome-model'  { return @("$local\Google\Chrome\User Data\OptGuideOnDeviceModel") }
        'firefox-cache' { return @(Get-ChildItem -LiteralPath "$local\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'cache2' }) }
        'wu'            { return @("$env:SystemRoot\SoftwareDistribution\Download") }
        'devcache'      { return @("$HomeDir\.cache\selenium", "$HomeDir\.cache\puppeteer", "$local\Cypress\Cache", "$local\node-gyp\Cache") }
        'build-cache'   { return @("$HomeDir\.m2\repository", "$HomeDir\.nuget\packages", "$HomeDir\.gradle\caches", "$local\NuGet\v3-cache") }
        'recycle-bin' {
            $found = @()
            foreach ($drv in [IO.DriveInfo]::GetDrives()) {
                if ($drv.DriveType -eq [IO.DriveType]::Fixed -and $drv.IsReady) { $found += $drv.Name + '$Recycle.Bin' }
            }
            return $found
        }
        'browser-cache' {
            $found = @()
            foreach ($ud in @("$local\Microsoft\Edge\User Data", "$local\Google\Chrome\User Data")) {
                if (-not [IO.Directory]::Exists($ud)) { continue }
                $found += "$ud\GrShaderCache", "$ud\ShaderCache"
                foreach ($prof in @(Get-ChildItem -LiteralPath $ud -Directory -ErrorAction SilentlyContinue)) {
                    # chỉ thư mục profile thật (có file Preferences); bỏ Service Worker\CacheStorage vì đó là dữ liệu offline của site
                    if (-not [IO.File]::Exists((Join-Path $prof.FullName 'Preferences'))) { continue }
                    foreach ($n in @('Cache', 'Code Cache', 'GPUCache', 'DawnCache')) { $found += Join-Path $prof.FullName $n }
                }
            }
            # WebView2 của app khác (thành phần Windows, SortSite): cùng cấu trúc thư mục cache như Edge
            foreach ($wv in @(Get-ChildItem -Path "$local\Packages\*\LocalState\EBWebView\Default", "$local\PowerMapper Software\SortSite\EdgeApp*\EBWebView\Default" -Directory -ErrorAction SilentlyContinue)) {
                foreach ($n in @('Cache', 'Code Cache', 'GPUCache')) { $found += Join-Path $wv.FullName $n }
            }
            return $found
        }
        'windows-logs' {
            $found = @("$env:SystemRoot\Panther", "$env:ProgramData\Microsoft\Windows\WER", "$env:ProgramData\USOShared\Logs", "$env:ProgramData\Microsoft\EdgeUpdate\Log")
            # Windows\Logs trừ MeasuredBoot (log đo lường khởi động của lần boot hiện tại)
            foreach ($ld in @(Get-ChildItem -LiteralPath "$env:SystemRoot\Logs" -Directory -ErrorAction SilentlyContinue)) {
                if ($ld.Name -ne 'MeasuredBoot') { $found += $ld.FullName }
            }
            foreach ($pf in @(@(${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramFiles) | Where-Object { $_ } | Select-Object -Unique)) {
                foreach ($g in @("$pf\MongoDB\Server\*\log", "$pf\Microsoft SQL Server\*\Setup Bootstrap\Log")) {
                    foreach ($m in @(Get-Item -Path $g -ErrorAction SilentlyContinue)) { $found += $m.FullName }
                }
            }
            return $found
        }
        'google-updater' {
            $found = @()
            foreach ($pf in @(@(${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramFiles) | Where-Object { $_ } | Select-Object -Unique)) { $found += "$pf\Google\GoogleUpdater\crx_cache" }
            return $found
        }
        'zap-sessions'  { return @("$HomeDir\ZAP\sessions", "$HomeDir\OWASP ZAP\sessions") }
        'screamingfrog' { return @("$HomeDir\.ScreamingFrogSEOSpider\ProjectInstanceData") }
        default         { return @() }
    }
}

# Xoá thư mục nếu đã rỗng. Dùng .NET thay cho Remove-Item vì Remove-Item hỏi xác nhận khi thư mục còn file (có thể treo script).
function Remove-EmptyDir([string]$dirPath) {
    $p = $dirPath
    if ($p -match '^[A-Za-z]:\\') { $p = '\\?\' + $p }
    try { [IO.Directory]::Delete($p, $false) } catch { }
}

# Mốc hoạt động của project: file mới nhất trong cây thư mục project (không đi vào node_modules, .git, symlink/junction)
# cộng các tệp theo dõi của git. Quá 50.000 file thì coi như đang hoạt động (an toàn: không xoá).
function Get-ProjectNewest([string]$proj) {
    $newest = [DateTime]::MinValue
    $count = 0
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($proj)
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        $di = New-Object System.IO.DirectoryInfo($cur)
        foreach ($f in $di.GetFiles()) {
            $count++
            if ($f.LastWriteTime -gt $newest) { $newest = $f.LastWriteTime }
        }
        if ($count -gt 50000) { return [DateTime]::MaxValue }
        foreach ($d in $di.GetDirectories()) {
            if ($d.Name -eq 'node_modules' -or $d.Name -eq '.git') { continue }
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $stack.Push($d.FullName)
        }
    }
    foreach ($g in @('index', 'HEAD', 'FETCH_HEAD', 'ORIG_HEAD')) {
        $gf = Join-Path $proj ('.git\' + $g)
        if ([IO.File]::Exists($gf)) {
            $t = [IO.File]::GetLastWriteTime($gf)
            if ($t -gt $newest) { $newest = $t }
        }
    }
    return $newest
}

# Dòng lệnh của mọi tiến trình đang chạy (chuẩn hoá '/' thành '\'). Không đọc được (WMI hỏng/bị chặn) thì đặt $state.CimFailed:
# người gọi PHẢI dừng, không được coi như "không có tiến trình nào".
function Get-ProcessCommandLines($state) {
    try {
        return @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop | ForEach-Object { $_.CommandLine } | Where-Object { $_ } | ForEach-Object { $_.Replace('/', '\') })
    } catch {
        $state.CimFailed = $true
        return @()
    }
}

function Test-ProjectBusy([string]$projDir, [string[]]$cmdLines) {
    foreach ($pl in $cmdLines) {
        if ($pl.IndexOf($projDir, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

# Các node_modules cấp project ở thư mục của user và các ổ cố định khác (NTFS/ReFS), đã qua chốt chặn chung:
# project có package.json cạnh node_modules; node_modules là thư mục thật (không junction/symlink) và không nằm trong app Electron (resources\app);
# không đi vào node_modules, thư mục bắt đầu bằng '.', AppData, Program Files, thư mục runner CI (tên actions-runner*/runner*, hoặc có file .runner),
# thư mục "extensions", symlink/junction. Thư mục của user được duyệt trước; mỗi lần duyệt tối đa 1.000.000 thư mục (chạm trần thì cảnh báo).
function Get-NodeModulesCandidates {
    $roots = @($HomeDir)
    $sys = $env:SystemDrive + '\'
    foreach ($drv in [IO.DriveInfo]::GetDrives()) {
        if ($drv.DriveType -eq [IO.DriveType]::Fixed -and $drv.IsReady -and ($drv.Name -ne $sys) -and ($drv.DriveFormat -eq 'NTFS' -or $drv.DriveFormat -eq 'ReFS')) { $roots += $drv.Name }
    }
    $skip = @('AppData', '$Recycle.Bin', 'System Volume Information', 'Windows', 'Program Files', 'Program Files (x86)', 'ProgramData',
              'scoop', 'inetpub', 'actions-runner', '_work', '_actions', '_tool', 'hostedtoolcache', 'WindowsApps', 'MSOCache',
              'Recovery', 'PerfLogs', 'Config.Msi', 'conda', 'miniconda3', 'anaconda3', 'extensions')
    $skipLike = @('actions-runner*', 'runner*')
    $found = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    for ($i = $roots.Count - 1; $i -ge 0; $i--) {
        $r = $roots[$i]
        if ($r -and [IO.Directory]::Exists($r) -and $seen.Add($r)) { $stack.Push($r) }
    }
    $visited = 0
    while ($stack.Count -gt 0 -and $visited -lt 1000000) {
        $cur = $stack.Pop()
        $visited++
        if ([IO.File]::Exists((Join-Path $cur '.runner'))) { continue }
        $subs = $null
        try { $subs = [IO.Directory]::GetDirectories($cur) } catch { continue }
        foreach ($sub in $subs) {
            $name = [IO.Path]::GetFileName($sub)
            if ($name -eq 'node_modules') {
                try {
                    if (([IO.File]::GetAttributes($sub) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if ($sub.IndexOf('\resources\app', [StringComparison]::OrdinalIgnoreCase) -ge 0) { continue }
                    if (-not [IO.File]::Exists((Join-Path $cur 'package.json'))) { continue }
                    $found.Add($sub)
                } catch { }
                continue
            }
            if ($name.StartsWith('.') -or ($skip -contains $name)) { continue }
            $skipThis = $false
            foreach ($pat in $skipLike) { if ($name -like $pat) { $skipThis = $true } }
            if ($skipThis) { continue }
            try {
                if (([IO.File]::GetAttributes($sub) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            } catch { continue }
            if ($seen.Add($sub)) { $stack.Push($sub) }
        }
    }
    if ($stack.Count -gt 0) { Write-Warning 'Dừng tìm node_modules vì quá nhiều thư mục (ổ rất lớn); phần chưa duyệt không bị đụng tới.' }
    return @($found)
}

# node_modules của project KHÔNG hoạt động từ trước $cutoff. Chỉ chọn khi tất cả cùng đúng:
#  - project có lockfile (npm ci mới cài lại được);
#  - không file nào trong project (code, config, build, git) và thư mục node_modules được sửa từ mốc đó;
#  - không có tiến trình nào đang chạy với đường dẫn project trong dòng lệnh.
# Không đọc được danh sách tiến trình thì không chọn gì ($state.CimFailed). Lỗi ở một ứng viên thì bỏ qua ứng viên đó.
function Find-OldNodeModules([datetime]$cutoff, $state) {
    $cmd = @(Get-ProcessCommandLines $state)
    if ($state.CimFailed) { return @() }
    $found = New-Object 'System.Collections.Generic.List[string]'
    foreach ($nm in @(Get-NodeModulesCandidates)) {
        try {
            $cur = [IO.Path]::GetDirectoryName($nm)
            $hasLock = $false
            foreach ($lf in @('package-lock.json', 'npm-shrinkwrap.json', 'yarn.lock', 'pnpm-lock.yaml')) {
                if ([IO.File]::Exists((Join-Path $cur $lf))) { $hasLock = $true }
            }
            if (-not $hasLock) { continue }
            if (Test-ProjectBusy $cur $cmd) { $state.Busy++; continue }
            $newest = Get-ProjectNewest $cur
            $t = [IO.Directory]::GetLastWriteTime($nm)
            if ($t -gt $newest) { $newest = $t }
            if ($newest -lt $cutoff) { $found.Add($nm) }
        } catch { }
    }
    return @($found)
}

# node_modules này có axios không: trực tiếp (node_modules\axios) hoặc lồng một cấp (node_modules\<package>\node_modules\axios, kể cả @scope).
function Test-NodeModulesHasAxios([string]$nm) {
    try {
        if ([IO.File]::Exists($nm + '\axios\package.json')) { return $true }
        foreach ($pkg in [IO.Directory]::GetDirectories($nm)) {
            if ([IO.Path]::GetFileName($pkg).StartsWith('@')) {
                foreach ($sp in [IO.Directory]::GetDirectories($pkg)) {
                    if ([IO.File]::Exists($sp + '\node_modules\axios\package.json')) { return $true }
                }
            } elseif ([IO.File]::Exists($pkg + '\node_modules\axios\package.json')) {
                return $true
            }
        }
    } catch { }
    return $false
}

# node_modules (cấp project) có axios, để xoá TRỌN. Không cần lockfile hay tuổi project (theo yêu cầu chủ máy); các chốt chặn chung nằm ở
# Get-NodeModulesCandidates. Bỏ qua project đang có tiến trình chạy với đường dẫn project (đếm vào $state.Busy); không đọc được danh sách
# tiến trình thì không chọn gì ($state.CimFailed).
function Find-AxiosNodeModules($state) {
    $cmd = @(Get-ProcessCommandLines $state)
    if ($state.CimFailed) { return @() }
    $found = New-Object 'System.Collections.Generic.List[string]'
    foreach ($nm in @(Get-NodeModulesCandidates)) {
        try {
            if (-not (Test-NodeModulesHasAxios $nm)) { continue }
            if (Test-ProjectBusy ([IO.Path]::GetDirectoryName($nm)) $cmd) { $state.Busy++; continue }
            $found.Add($nm)
        } catch { }
    }
    return @($found)
}

# Bằng chứng axios/plain-crypto-js của một node_modules, đọc TRƯỚC khi xoá để report không mất dấu: phiên bản axios (trực tiếp và lồng một cấp),
# thư mục plain-crypto-js, và lockfile của project có nhắc plain-crypto-js hay không.
function Get-AxiosEvidence([string]$nm) {
    $pk = New-Object 'System.Collections.Generic.List[object]'
    $ioc = New-Object 'System.Collections.Generic.List[string]'
    try {
        $dirs = New-Object 'System.Collections.Generic.List[string]'
        $dirs.Add($nm + '\axios')
        foreach ($pkg in [IO.Directory]::GetDirectories($nm)) {
            if ([IO.Path]::GetFileName($pkg).StartsWith('@')) {
                foreach ($sp in [IO.Directory]::GetDirectories($pkg)) { $dirs.Add($sp + '\node_modules\axios') }
            } else {
                $dirs.Add($pkg + '\node_modules\axios')
            }
        }
        foreach ($d in $dirs) {
            $f = $d + '\package.json'
            if (-not [IO.File]::Exists($f)) { continue }
            $v = ''
            $m = [regex]::Match([IO.File]::ReadAllText($f), '"version"\s*:\s*"(\d[^"]*)"')
            if ($m.Success) { $v = $m.Groups[1].Value }
            $pk.Add([string[]]@('axios', $d, $v, 'removed'))
        }
        if ([IO.Directory]::Exists($nm + '\plain-crypto-js')) { $pk.Add([string[]]@('plain-crypto-js', $nm + '\plain-crypto-js', '', 'removed')) }
        $proj = [IO.Path]::GetDirectoryName($nm)
        foreach ($lf in @('package-lock.json', 'npm-shrinkwrap.json', 'yarn.lock', 'pnpm-lock.yaml')) {
            $lp = Join-Path $proj $lf
            if ([IO.File]::Exists($lp) -and ([IO.File]::ReadAllText($lp).IndexOf('plain-crypto-js', [StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                $ioc.Add('Lockfile nhắc plain-crypto-js: ' + $lp)
            }
        }
    } catch { }
    return [pscustomobject]@{ Packages = $pk; Ioc = $ioc }
}

# Máy cullat? Kiểm tra cả COMPUTERNAME (bị cắt 15 ký tự), MachineName và tên DNS. Không đọc được tên nào thì coi như máy cullat (không xoá).
function Test-CullatHost {
    $names = @($env:COMPUTERNAME, [Environment]::MachineName)
    try { $names += [Net.Dns]::GetHostName() } catch { }
    $any = $false
    foreach ($n in $names) {
        if ($n) {
            $any = $true
            if ($n -match 'cullat') { return $true }
        }
    }
    return (-not $any)
}

# Chỉ true khi đọc được ít nhất một tên máy và tên đó chứa 'cullat'. Khác Test-CullatHost: không đọc được tên thì trả false (không xoá gì).
function Test-ConfirmedCullatHost {
    $names = @($env:COMPUTERNAME, [Environment]::MachineName)
    try { $names += [Net.Dns]::GetHostName() } catch { }
    foreach ($n in $names) {
        if ($n -and $n -match 'cullat') { return $true }
    }
    return $false
}

function Find-GitExe {
    $cmd = Get-Command -Name 'git.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, "$env:LOCALAPPDATA\Programs")) {
        if ($pf -and $pf -match '^[A-Za-z]:\\') {
            $g = $pf + '\Git\cmd\git.exe'
            if ([IO.File]::Exists($g)) { return $g }
        }
    }
    return $null
}

# Chạy git qua .NET, không dùng lệnh ngoài của PowerShell: stderr của git sẽ thành lỗi dừng script vì $ErrorActionPreference = 'Stop'.
# Trả về Code (-1 nếu không chạy được hoặc quá 5 phút) và Out. GIT_OPTIONAL_LOCKS=0: git status không ghi lại index của repo.
function Invoke-GitText([string]$git, [string]$repo, [string]$gitArgs) {
    $code = -1
    $text = ''
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $git
        # core.fsmonitor=false: không dựng daemon giữ handle thư mục repo (làm xoá dở)
        $psi.Arguments = '-C "' + $repo + '" -c core.fsmonitor=false ' + $gitArgs
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $psi.EnvironmentVariables['GIT_OPTIONAL_LOCKS'] = '0'
        $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
        # biến môi trường có thể trỏ git sang repo khác
        $psi.EnvironmentVariables.Remove('GIT_DIR')
        $psi.EnvironmentVariables.Remove('GIT_WORK_TREE')
        $p = [System.Diagnostics.Process]::Start($psi)
        $errTask = $p.StandardError.ReadToEndAsync()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        # đọc xong đầu ra rồi mới lấy mã thoát; lỗi/quá hạn thì Code = -1 (không bao giờ thành "sạch")
        if ($p.WaitForExit(300000) -and $outTask.Wait(60000)) {
            $text = $outTask.Result
            $code = $p.ExitCode
        } else {
            try { $p.Kill() } catch { }
        }
    } catch {
        $code = -1
        $text = ''
    }
    return [pscustomobject]@{ Code = $code; Out = $text }
}

# Lý do KHÔNG được xoá repo (Reason rỗng = được xoá). Phải là repo git có remote, không có thay đổi/file chưa commit, không stash,
# không commit nào chưa có trên remote, không submodule. Git lỗi hay không chạy được thì coi như không an toàn.
# Ignored: file/thư mục bị .gitignore (trừ node_modules) sẽ mất cùng repo, vd. .env.
# $allowDirty: thay đổi/file chưa commit không chặn (repo xoá cưỡng bức); chúng được trả về trong Dirty, các kiểm tra còn lại vẫn chạy.
function Get-RepoBlocker([string]$git, [string]$repo, [bool]$allowDirty) {
    $ign = New-Object 'System.Collections.Generic.List[string]'
    $dirty = New-Object 'System.Collections.Generic.List[string]'
    $res = [pscustomobject]@{ Reason = ''; Ignored = $ign; Dirty = $dirty }
    if (-not [IO.Directory]::Exists($repo + '\.git') -or -not [IO.File]::Exists($repo + '\.git\HEAD')) { $res.Reason = 'không có thư mục .git hợp lệ nên không kiểm tra được'; return $res }
    if ([IO.File]::Exists($repo + '\.gitmodules')) { $res.Reason = 'có submodule'; return $res }
    if ([IO.Directory]::Exists($repo + '\.git\worktrees')) { $res.Reason = 'có git worktree'; return $res }
    # git phải đang làm việc đúng trên thư mục này, không phải repo cha
    $r = Invoke-GitText $git $repo 'rev-parse --show-toplevel'
    if ($r.Code -ne 0) { $res.Reason = 'git rev-parse lỗi (mã ' + $r.Code + ')'; return $res }
    if ($r.Out.Trim().Replace('/', '\').TrimEnd('\') -ne $repo.TrimEnd('\')) { $res.Reason = 'git không nhận thư mục này là gốc của một repo'; return $res }
    $r = Invoke-GitText $git $repo 'remote'
    if ($r.Code -ne 0) { $res.Reason = 'git remote lỗi (mã ' + $r.Code + ')'; return $res }
    if (-not $r.Out.Trim()) { $res.Reason = 'repo không có remote nào'; return $res }
    $r = Invoke-GitText $git $repo 'status --porcelain --ignored --untracked-files=normal'
    if ($r.Code -ne 0) { $res.Reason = 'git status lỗi (mã ' + $r.Code + ')'; return $res }
    foreach ($line in ($r.Out -split "`n")) {
        $l = $line.TrimEnd("`r")
        if (-not $l.Trim()) { continue }
        if ($l.StartsWith('!! ')) {
            $ip = $l.Substring(3).Trim('"')
            if ($ip -notmatch '(^|/)node_modules/?$') {
                $ign.Add($ip)
                $inner = $repo + '\' + $ip.TrimEnd('/').Replace('/', '\') + '\.git'
                if ([IO.Directory]::Exists($inner) -or [IO.File]::Exists($inner)) { $res.Reason = 'có repo git lồng trong thư mục bị .gitignore: ' + $ip; return $res }
            }
        } else {
            $dirty.Add($l.Trim())
        }
    }
    if ($dirty.Count -gt 0 -and -not $allowDirty) { $res.Reason = 'có thay đổi hoặc file chưa commit'; return $res }
    $r = Invoke-GitText $git $repo 'stash list'
    if ($r.Code -ne 0) { $res.Reason = 'git stash lỗi (mã ' + $r.Code + ')'; return $res }
    if ($r.Out.Trim()) { $res.Reason = 'có stash'; return $res }
    $r = Invoke-GitText $git $repo 'log HEAD --branches --tags --not --remotes --oneline -n 1'
    if ($r.Code -ne 0) { $res.Reason = 'git log lỗi (mã ' + $r.Code + ')'; return $res }
    if ($r.Out.Trim()) { $res.Reason = 'có commit chưa push'; return $res }
    return $res
}

# Các thư mục node_modules trong repo (tối đa 8 cấp thư mục con, vd. packages\lambda\node_modules); không đi vào node_modules, .git, symlink/junction.
function Get-RepoNodeModules([string]$repo) {
    $found = New-Object 'System.Collections.Generic.List[string]'
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@($repo, 0))
    while ($stack.Count -gt 0) {
        $top = $stack.Pop()
        $dir = [string]$top[0]
        $depth = [int]$top[1]
        $subs = $null
        try { $subs = [IO.Directory]::GetDirectories($dir) } catch { continue }
        foreach ($s in $subs) {
            try {
                if (([IO.File]::GetAttributes($s) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $name = [IO.Path]::GetFileName($s)
                if ($name -eq 'node_modules') { $found.Add($s); continue }
                if ($name -eq '.git') { continue }
                if ($depth -lt 8) { $stack.Push(@($s, ($depth + 1))) }
            } catch { continue }
        }
    }
    return $found
}

# Mục 'cullat-repos'. Điền kết quả vào $res (không trả về gì). Bỏ qua cả mục nếu không chắc hostname là máy cullat.
function Invoke-CleanCullatRepos($res, [bool]$simulate) {
    if (-not (Test-ConfirmedCullatHost)) {
        $res.Status = 'bỏ qua - chỉ chạy trên máy hostname chứa "cullat"'
        return
    }
    $base = $HomeDir + '\projects'
    if ($base -notmatch '^[A-Za-z]:\\' -or -not [IO.Directory]::Exists($base)) {
        $res.Status = 'không có thư mục ' + $base
        return
    }
    if (([IO.File]::GetAttributes($base) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        $res.Status = 'bỏ qua - ' + $base + ' là symlink/junction'
        return
    }
    $git = Find-GitExe
    $busyState = @{ Busy = 0; CimFailed = $false }
    $cleaner = $CleanerType::new($simulate, [DateTime]::MaxValue)
    $jobs = New-Object 'System.Collections.Generic.List[object]'
    foreach ($n in $CullatRepos) { $jobs.Add([pscustomobject]@{ Name = $n; Whole = $true; Force = ($CullatForceRepos -contains $n) }) }
    foreach ($n in $CullatNodeModulesOnly) { $jobs.Add([pscustomobject]@{ Name = $n; Whole = $false; Force = $false }) }
    $wholeDone = 0
    $nmDone = 0
    $skipped = New-Object 'System.Collections.Generic.List[string]'
    $lost = New-Object 'System.Collections.Generic.List[string]'
    $forced = New-Object 'System.Collections.Generic.List[string]'
    if ($simulate) { Write-Host '  Các repo / thư mục sẽ xoá, dung lượng và đường dẫn:' }
    foreach ($job in $jobs) {
        $repo = $base + '\' + $job.Name
        if (-not [IO.Directory]::Exists($repo)) { continue }
        try {
            # chốt chặn: không bao giờ đi vào symlink/junction
            if (([IO.File]::GetAttributes($repo) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $skipped.Add($job.Name + ' (symlink/junction)'); continue }
            # chụp danh sách tiến trình ngay trước khi xoá; không đọc được thì dừng hẳn, không coi như "không có tiến trình nào"
            $cmdNow = @(Get-ProcessCommandLines $busyState)
            if ($busyState.CimFailed) { break }
            if (Test-ProjectBusy $repo $cmdNow) { $skipped.Add($job.Name + ' (đang có tiến trình chạy)'); continue }
            $ignored = @()
            if ($job.Whole) {
                if (-not $git) { $skipped.Add($job.Name + ' (không tìm thấy git)'); continue }
                $chk = Get-RepoBlocker $git $repo ([bool]$job.Force)
                if ($chk.Reason) { $skipped.Add($job.Name + ' (' + $chk.Reason + ')'); continue }
                $ignored = @($chk.Ignored)
                # chỉ tới đây với Dirty khác rỗng khi repo thuộc $CullatForceRepos: ghi lại thay đổi chưa commit trước khi xoá
                if ($chk.Dirty.Count -gt 0) {
                    $sample = (@($chk.Dirty | Select-Object -First 3) -join ', ')
                    $forced.Add($job.Name + ' (' + $chk.Dirty.Count + ' mục chưa commit: ' + $sample + ')')
                    Write-Host ('      xoá cưỡng bức, bỏ qua ' + $chk.Dirty.Count + ' mục chưa commit: ' + $sample)
                }
            }
            $nmList = @(Get-RepoNodeModules $repo)
            # bằng chứng axios đọc TRƯỚC khi xoá để report không mất dấu bản độc
            foreach ($nm in $nmList) {
                $ev = Get-AxiosEvidence $nm
                foreach ($pe in $ev.Packages) { $res.Axios.Add($pe) }
                foreach ($qe in $ev.Ioc) { $res.AxiosIoc.Add($qe) }
            }
            if ($job.Whole) {
                $before = $cleaner.Bytes
                $cleaner.Run($repo)
                if (-not $simulate) { Remove-EmptyDir $repo }
                $sizeText = Format-Kb ([long][math]::Floor([double]($cleaner.Bytes - $before) / 1024))
                if (-not $simulate -and [IO.Directory]::Exists($repo)) {
                    Write-Host ('    xoá dở {0,10}  {1} (còn file đang được dùng)' -f $sizeText, $repo)
                    $skipped.Add($job.Name + ' (xoá dở, còn file đang được dùng)')
                } else {
                    if ($simulate) { Write-Host ('    {0,10}  {1}' -f $sizeText, $repo) } else { Write-Host ('    đã xoá {0,10}  {1}' -f $sizeText, $repo) }
                    $wholeDone++
                    if ($ignored.Count -gt 0) {
                        $shown = (@($ignored | Select-Object -First 3) -join ', ')
                        if ($ignored.Count -gt 3) { $shown += ', ... (' + $ignored.Count + ' mục)' }
                        $lost.Add($job.Name + ': ' + $shown)
                        Write-Host ('      kèm file bị .gitignore: ' + $shown)
                    }
                }
            } else {
                foreach ($nm in $nmList) {
                    if (([IO.File]::GetAttributes($nm) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    $before = $cleaner.Bytes
                    $cleaner.Run($nm)
                    if (-not $simulate) { Remove-EmptyDir $nm }
                    $sizeText = Format-Kb ([long][math]::Floor([double]($cleaner.Bytes - $before) / 1024))
                    if (-not $simulate -and [IO.Directory]::Exists($nm)) {
                        Write-Host ('    xoá dở {0,10}  {1} (còn file đang được dùng)' -f $sizeText, $nm)
                        $skipped.Add($job.Name + ' (node_modules xoá dở: ' + $nm.Substring($repo.Length + 1) + ')')
                    } else {
                        if ($simulate) { Write-Host ('    {0,10}  {1}' -f $sizeText, $nm) } else { Write-Host ('    đã xoá {0,10}  {1}' -f $sizeText, $nm) }
                        $nmDone++
                    }
                }
            }
        } catch {
            $skipped.Add($job.Name + ' (lỗi: ' + $_.Exception.Message + ')')
        }
    }
    $res.Bytes = $cleaner.Bytes
    $res.Files = $cleaner.Files
    $res.Failed = $cleaner.Failed
    $verb = 'đã xoá'
    if ($simulate) { $verb = 'sẽ xoá' }
    $parts = New-Object 'System.Collections.Generic.List[string]'
    if ($wholeDone -gt 0 -or $nmDone -gt 0) { $parts.Add($verb + ' ' + $wholeDone + ' repo (cả thư mục) và ' + $nmDone + ' thư mục node_modules của gravity-cullat') }
    if ($busyState.CimFailed) { $parts.Add('dừng - không đọc được danh sách tiến trình (WMI) nên không dám xoá tiếp') }
    if ($skipped.Count -gt 0) {
        $more = ''
        if ($skipped.Count -gt 8) { $more = '; ...' }
        $parts.Add('bỏ qua ' + $skipped.Count + ': ' + (@($skipped | Select-Object -First 8) -join '; ') + $more)
    }
    if ($forced.Count -gt 0) { $parts.Add('xoá cưỡng bức ' + $forced.Count + ' repo có thay đổi chưa commit: ' + (@($forced | Select-Object -First 8) -join '; ')) }
    if ($lost.Count -gt 0) { $parts.Add('file bị .gitignore xoá kèm: ' + (@($lost | Select-Object -First 5) -join ' | ')) }
    if ($cleaner.Failed -gt 0) { $parts.Add('' + $cleaner.Failed + ' file đang được dùng, bỏ qua') }
    if ($parts.Count -gt 0) { $res.Status = ($parts -join ' | ') } else { $res.Status = 'không có gì để dọn' }
}

# Mỗi thư mục con của $root là một "đơn vị" (vd. một lần crawl): chỉ xoá nguyên đơn vị khi file mới nhất bên trong cũ hơn mốc.
# Không xoá lẻ từng file, vì đơn vị còn đang dùng mà mất vài file thì hỏng cả dữ liệu.
function Clear-OldUnits($cleaner, [string]$root, [datetime]$cutoff, [bool]$simulate) {
    if (-not [IO.Directory]::Exists($root)) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $newest = (Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property LastWriteTime -Maximum).Maximum
        if (-not $newest -or $newest -ge $cutoff) { continue }
        $cleaner.Run($d.FullName)
        if (-not $simulate) { Remove-EmptyDir $d.FullName }
    }
}

# $simulate: chỉ đo, không xoá gì. Luôn trả về đúng 1 object.
function Invoke-CleanItem($item, [bool]$simulate, [bool]$isAdmin) {
    $res = [pscustomobject]@{ Key = $item.Key; Name = $item.Name; Bytes = 0L; Files = 0L; Failed = 0L; Status = ''; Axios = (New-Object 'System.Collections.Generic.List[object]'); AxiosIoc = (New-Object 'System.Collections.Generic.List[string]') }
    if ($item.Admin -and -not $isAdmin) {
        $res.Status = 'bỏ qua - cần chạy PowerShell bằng quyền Administrator'
        return $res
    }
    # xoá node_modules có axios chỉ trên máy hostname KHÔNG chứa 'cullat' (máy cullat giữ nguyên); không đọc được hostname thì cũng bỏ qua
    if ($item.Key -eq 'node-modules-axios' -and (Test-CullatHost)) {
        $res.Status = 'bỏ qua - hostname chứa "cullat" (hoặc không đọc được hostname)'
        return $res
    }
    # Out-Null: hàm này chỉ điền $res; đầu ra lạc (nếu có) sẽ làm Invoke-CleanItem trả về nhiều hơn 1 object
    if ($item.Key -eq 'cullat-repos') {
        Invoke-CleanCullatRepos $res $simulate | Out-Null
        return $res
    }

    if ($item.Key -eq 'hibernate') {
        $hf = $env:SystemDrive + '\hiberfil.sys'
        if (-not [IO.File]::Exists($hf)) {
            $res.Status = 'không có (Hibernate đã tắt)'
            return $res
        }
        $res.Bytes = (New-Object System.IO.FileInfo($hf)).Length
        $res.Files = 1L
        if (-not $simulate) {
            & powercfg.exe /h off | Out-Null
            if ($LASTEXITCODE -ne 0) {
                $res.Bytes = 0L
                $res.Files = 0L
                $res.Status = 'lỗi - powercfg /h off thất bại'
            }
        }
        return $res
    }

    $cutoff = [DateTime]::MaxValue
    if ($item.Key -eq 'temp') { $cutoff = (Get-Date).AddDays(-1) }
    if ($item.Key -eq 'zap-sessions' -or $item.Key -eq 'screamingfrog' -or $item.Key -eq 'windows-logs') { $cutoff = (Get-Date).AddDays(-$OlderThanDays) }
    $nmDays = [math]::Max($OlderThanDays, 90)
    if ($item.Key -eq 'node-modules-old') { $cutoff = (Get-Date).AddDays(-$nmDays) }
    $isNm = ($item.Key -eq 'node-modules-old' -or $item.Key -eq 'node-modules-axios')
    $busyState = @{ Busy = 0; CimFailed = $false }
    # node_modules được chọn rồi xoá TRỌN: không để Cleaner giữ lại vài file mới (sẽ để lại node_modules hỏng một nửa)
    if ($isNm) {
        $cleaner = $CleanerType::new($simulate, [DateTime]::MaxValue)
    } else {
        $cleaner = $CleanerType::new($simulate, $cutoff)
    }

    # Windows Update giữ file trong Download: dừng dịch vụ trong lúc xoá rồi bật lại đúng cái đã chạy
    $stopped = @()
    if ($item.Key -eq 'wu' -and -not $simulate) {
        $stopped = @(Get-Service -Name wuauserv, bits -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
        if ($stopped.Count -gt 0) { $stopped | Stop-Service -Force -ErrorAction SilentlyContinue }
    }
    try {
        if ($item.Key -eq 'node-modules-old') {
            $targets = @(Find-OldNodeModules $cutoff $busyState)
        } elseif ($item.Key -eq 'node-modules-axios') {
            $targets = @(Find-AxiosNodeModules $busyState)
        } else {
            $targets = @(Get-CleanTargets $item.Key)
        }
        if ($isNm -and $simulate -and $targets.Count -gt 0) {
            Write-Host ('  Các node_modules sẽ xoá (' + $targets.Count + '), đường dẫn và dung lượng:')
        }
        foreach ($t in $targets) {
            if (-not $t) { continue }
            # đường dẫn phải có ổ đĩa: biến môi trường rỗng sẽ cho đường dẫn tương đối như \Google\GoogleUpdater\crx_cache
            if ($t -notmatch '^[A-Za-z]:\\') { continue }
            # TEMP trỏ nhầm sang thư mục không phải temp thì không đụng vào
            if ($item.Key -eq 'temp' -and [IO.Path]::GetFileName($t.TrimEnd([char[]]'\/')) -notmatch 'te?mp') {
                $res.Status = 'bỏ qua - thư mục TEMP bất thường: ' + $t
                continue
            }
            try {
                if ($item.Key -eq 'screamingfrog') {
                    Clear-OldUnits $cleaner $t $cutoff $simulate
                } elseif ($isNm) {
                    # chốt chặn lần hai: không bao giờ đi vào symlink/junction
                    if (([IO.File]::GetAttributes($t) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (-not $simulate) {
                        # chụp lại danh sách tiến trình ngay trước khi xoá (tiến trình có thể khởi động trong lúc tìm kiếm)
                        $cmdNow = @(Get-ProcessCommandLines $busyState)
                        if ($busyState.CimFailed) { continue }
                        if (Test-ProjectBusy ([IO.Path]::GetDirectoryName($t)) $cmdNow) { $busyState.Busy++; continue }
                    }
                    # bằng chứng axios đọc TRƯỚC khi xoá để report không mất dấu bản độc
                    if ($item.Key -eq 'node-modules-axios') {
                        $ev = Get-AxiosEvidence $t
                        foreach ($pe in $ev.Packages) { $res.Axios.Add($pe) }
                        foreach ($qe in $ev.Ioc) { $res.AxiosIoc.Add($qe) }
                    }
                    $before = $cleaner.Bytes
                    $cleaner.Run($t)
                    $sizeText = Format-Kb ([long][math]::Floor([double]($cleaner.Bytes - $before) / 1024))
                    if ($simulate) { Write-Host ('    {0,10}  {1}' -f $sizeText, $t) } else { Write-Host ('    đã xoá {0,10}  {1}' -f $sizeText, $t) }
                    if (-not $simulate) { Remove-EmptyDir $t }
                } else {
                    $cleaner.Run($t)
                }
            } catch { $res.Status = 'lỗi - ' + $_.Exception.Message }
        }
    } finally {
        if ($stopped.Count -gt 0) { $stopped | Start-Service -ErrorAction SilentlyContinue }
    }
    $res.Bytes = $cleaner.Bytes
    $res.Files = $cleaner.Files
    $res.Failed = $cleaner.Failed
    if (-not $res.Status -and $isNm -and $busyState.CimFailed) {
        $res.Status = 'bỏ qua - không đọc được danh sách tiến trình (WMI) nên không dám xoá node_modules'
    }
    if (-not $res.Status -and $item.Key -eq 'node-modules-old' -and $targets.Count -gt 0) {
        $res.Status = '' + $targets.Count + ' thư mục node_modules (project không động tới trên ' + $nmDays + ' ngày)'
        if ($cleaner.Failed -gt 0) { $res.Status += '; ' + $cleaner.Failed + ' file đang được dùng, bỏ qua' }
    }
    if (-not $res.Status -and $item.Key -eq 'node-modules-axios' -and ($targets.Count -gt 0 -or $busyState.Busy -gt 0)) {
        $res.Status = '' + $targets.Count + ' thư mục node_modules có axios'
        if ($busyState.Busy -gt 0) { $res.Status += '; bỏ qua ' + $busyState.Busy + ' project đang có tiến trình chạy' }
        if ($cleaner.Failed -gt 0) { $res.Status += '; ' + $cleaner.Failed + ' file đang được dùng, bỏ qua' }
    }
    if (-not $res.Status -and $cleaner.Files -eq 0) { $res.Status = 'không có gì để dọn' }
    if (-not $res.Status -and $cleaner.Failed -gt 0) { $res.Status = '' + $cleaner.Failed + ' file đang được dùng, bỏ qua' }
    return $res
}

# Đo -> (chạy thử thì dừng) -> hỏi xác nhận -> xoá. Trả về $null nếu người dùng huỷ.
function Invoke-Clean([string[]]$keys, [bool]$simulate, [bool]$assumeYes) {
    $drive = $env:SystemDrive + '\'
    $isAdmin = Test-Admin
    $freeBefore = Get-FreeKb $drive
    $items = @($CleanCatalog | Where-Object { $keys -contains $_.Key })

    if ($simulate -or -not $assumeYes) {
        Write-Host 'Đang đo dung lượng có thể dọn...'
        $plan = @($items | ForEach-Object { Invoke-CleanItem $_ $true $isAdmin })
        Write-Host ''
        foreach ($r in $plan) {
            Write-Host ('  {0,-44} {1,10}  {2}' -f $r.Name, (Format-Kb ([long][math]::Floor($r.Bytes / 1024))), $r.Status)
        }
        $sum = ($plan | Measure-Object -Property Bytes -Sum).Sum
        Write-Host ('  Tổng có thể giải phóng: ' + (Format-Kb ([long][math]::Floor($sum / 1024))))
        Write-Host ''
        if ($simulate) {
            return [pscustomobject]@{ Results = $plan; DryRun = $true; Drive = $drive; FreeBeforeKb = $freeBefore; FreeAfterKb = $freeBefore }
        }
        try {
            $ans = Read-Host 'Xoá các mục trên? Hãy đóng các ứng dụng liên quan (trình duyệt, ZAP, Screaming Frog, job Selenium/Puppeteer) trước (y/N)'
        } catch {
            throw 'Không hỏi xác nhận được (chạy không tương tác). Thêm -Yes để bỏ qua bước hỏi.'
        }
        if ($ans -notmatch '^\s*(y|yes)\s*$') {
            Write-Host 'Đã huỷ dọn dẹp.'
            return $null
        }
    }

    Write-Host 'Đang dọn...'
    $results = @($items | ForEach-Object { Invoke-CleanItem $_ $false $isAdmin })
    $freeAfter = Get-FreeKb $drive
    foreach ($r in $results) {
        Write-Host ('  {0,-44} {1,10}  {2}' -f $r.Name, (Format-Kb ([long][math]::Floor($r.Bytes / 1024))), $r.Status)
    }
    $sum = ($results | Measure-Object -Property Bytes -Sum).Sum
    Write-Host ('Đã giải phóng {0}. Ổ {1} trống {2} -> {3}' -f (Format-Kb ([long][math]::Floor($sum / 1024))), $drive, (Format-Kb $freeBefore), (Format-Kb $freeAfter))
    return [pscustomobject]@{ Results = $results; DryRun = $false; Drive = $drive; FreeBeforeKb = $freeBefore; FreeAfterKb = $freeAfter }
}

function Add-CleanHtml($buf, $cr) {
    $sum = ($cr.Results | Measure-Object -Property Bytes -Sum).Sum
    $freed = Get-Html (Format-Kb ([long][math]::Floor($sum / 1024)))
    if ($cr.DryRun) {
        $buf.Add('<h2>Dọn dẹp - chạy thử (chưa xoá gì)</h2>')
        $buf.Add('<p>Có thể giải phóng <b>' + $freed + '</b>.</p>')
    } else {
        $buf.Add('<h2>Đã dọn</h2>')
        $buf.Add('<p>Giải phóng <b>' + $freed + '</b>. Ổ ' + (Get-Html $cr.Drive) + ' trống ' + (Get-Html (Format-Kb $cr.FreeBeforeKb)) + ' &rarr; ' + (Get-Html (Format-Kb $cr.FreeAfterKb)) + '.</p>')
    }
    $buf.Add('<table><thead><tr><th>Mục</th><th>Dung lượng</th><th>File</th><th>Ghi chú</th></tr></thead><tbody>')
    foreach ($r in $cr.Results) {
        $buf.Add('<tr><td>' + (Get-Html $r.Name) + '</td><td>' + (Get-Html (Format-Kb ([long][math]::Floor($r.Bytes / 1024)))) + '</td><td>' + ('{0:N0}' -f $r.Files) + '</td><td class="hint">' + (Get-Html $r.Status) + '</td></tr>')
    }
    $buf.Add('</tbody></table>')
}

function Get-HtmlDoc([string]$title, $buf) {
    return ('<!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>' +
        (Get-Html $title) + '</title><style>' + $HtmlCss + '</style></head><body><main>' + ($buf -join "`n") + '</main></body></html>')
}

function Build-CleanOnlyHtml($cr, $runDate) {
    $B = New-Object 'System.Collections.Generic.List[string]'
    $title = 'Dọn dẹp ổ đĩa - ' + $runDate.ToString('yyyy-MM-dd HH:mm', $inv)
    $B.Add('<h1>' + (Get-Html $title) + '</h1>')
    Add-CleanHtml $B $cr
    return (Get-HtmlDoc $title $B)
}

# ---------------------------------------------------------------- axios: chờ quét + kiểm tra dấu vết RAT (chỉ đọc)
function Wait-Scan($scan, [string]$activity) {
    try {
        while (-not $scan.Done) {
            Write-Progress -Activity $activity -Status ('{0:N0} thư mục, {1:N0} file' -f $scan.DirCount, $scan.FileCount) -CurrentOperation $scan.Current
            Start-Sleep -Milliseconds 300
        }
    } finally {
        $scan.Cancel = $true
        Write-Progress -Activity $activity -Completed
    }
}

# Dấu vết RAT của bản axios độc (theo Datadog Security Labs). Không thấy chưa chứng minh máy sạch: mã độc tự xoá một phần dấu vết.
function Test-AxiosIoc {
    $found = New-Object 'System.Collections.Generic.List[string]'
    foreach ($f in @("$env:ProgramData\wt.exe", "$env:ProgramData\system.bat")) {
        if ($f -and [IO.File]::Exists($f)) { $found.Add('File: ' + $f) }
    }
    foreach ($d in @($env:TEMP, "$env:SystemRoot\Temp")) {
        if ($d -and [IO.Directory]::Exists($d)) {
            foreach ($t in @(Get-ChildItem -LiteralPath $d -Filter '6202033*' -Force -ErrorAction SilentlyContinue)) { $found.Add('File: ' + $t.FullName) }
        }
    }
    try {
        foreach ($hive in @(Get-ChildItem -Path 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
            $v = (Get-ItemProperty -Path ($hive.PSPath + '\Software\Microsoft\Windows\CurrentVersion\Run') -Name 'MicrosoftUpdate' -ErrorAction SilentlyContinue).MicrosoftUpdate
            if ($v) { $found.Add('Registry: ' + $hive.Name + '\Software\Microsoft\Windows\CurrentVersion\Run\MicrosoftUpdate = ' + $v) }
        }
    } catch { }
    try {
        foreach ($c in @(Get-DnsClientCache -ErrorAction SilentlyContinue | Where-Object { $_.Entry -like '*sfrclak*' })) { $found.Add('DNS cache: ' + $c.Entry) }
    } catch { }
    return @($found)
}

# ---------------------------------------------------------------- upload report + trang QR (-Upload)
# Trang QR: HTML tự chứa, mã QR tạo bằng JavaScript ngay trong trang (không gọi dịch vụ QR bên ngoài). Dữ liệu ở __DATA__, tiêu đề ở __TITLE__.
$QrPage = @'
<!doctype html>
<html lang="vi">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>__TITLE__</title>
<style>
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--card:#fff;--line:#e7e5e4;--accent:#2563eb;--warn-bg:#fef3c7;--warn-fg:#92400e}
@media (prefers-color-scheme:dark){:root{--bg:#171412;--fg:#f5f5f4;--muted:#a8a29e;--card:#201c1a;--line:#3a3532;--accent:#60a5fa;--warn-bg:#3b2f10;--warn-fg:#fcd34d}}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,"Segoe UI",sans-serif;padding:16px}
main{width:100%;max-width:440px;background:var(--card);border:1px solid var(--line);border-radius:12px;padding:24px;text-align:center}
h1{font-size:18px;margin:0 0 2px}
.sub{color:var(--muted);font-size:13px;margin:0 0 16px}
#qr{width:min(100%,340px);margin:0 auto;border-radius:8px;overflow:hidden;border:1px solid var(--line)}
#qr svg{display:block;width:100%;height:auto}
.hint{margin:14px 0 6px}
.url{word-break:break-all;font:12.5px Consolas,"Cascadia Mono",monospace;margin:6px 0 12px}
a{color:var(--accent)}
button{font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:6px;padding:6px 14px;cursor:pointer}
button:hover{background:var(--bg)}
.warn{background:var(--warn-bg);color:var(--warn-fg);border-radius:8px;padding:8px 12px;margin:16px 0 0;font-size:13px;text-align:left}
</style>
</head>
<body>
<main>
  <h1 id="t"></h1>
  <p class="sub" id="meta"></p>
  <div id="qr"></div>
  <p class="hint">Quét bằng điện thoại để mở report.</p>
  <div class="url"><a id="u" target="_blank" rel="noopener"></a></div>
  <button id="copy">Sao chép link</button>
  <div class="warn">Ai có link này đều xem được report (có tên thư mục và file trên máy). Không chia sẻ ra ngoài.</div>
</main>
<script id="data" type="application/json">__DATA__</script>
<script>
// Bộ mã hoá QR tối giản: chế độ byte, ECC mức M, tự chọn phiên bản 1-40 và mặt nạ.
// Theo ISO/IEC 18004. Hai bảng ECC_PER_BLOCK / NUM_BLOCKS (mức M) là dữ liệu chuẩn của tiêu chuẩn,
// chép từ Project Nayuki QR Code generator (MIT License, https://www.nayuki.io/page/qr-code-generator-library).
var Qr = (function () {
  'use strict';
  var ECC_PER_BLOCK = [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28];
  var NUM_BLOCKS = [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49];

  function utf8(s) {
    var out = [];
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length) { c = 0x10000 + ((c - 0xD800) << 10) + (s.charCodeAt(++i) - 0xDC00); }
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
      else if (c < 0x10000) out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      else out.push(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    }
    return out;
  }

  function numRawDataModules(ver) {
    var r = (16 * ver + 128) * ver + 64;
    if (ver >= 2) {
      var na = Math.floor(ver / 7) + 2;
      r -= (25 * na - 10) * na - 55;
      if (ver >= 7) r -= 36;
    }
    return r;
  }
  function numDataCodewords(ver) {
    return Math.floor(numRawDataModules(ver) / 8) - ECC_PER_BLOCK[ver] * NUM_BLOCKS[ver];
  }

  function gfMul(x, y) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >>> 7) * 0x11D);
      z ^= ((y >>> i) & 1) * x;
    }
    return z;
  }
  function rsDivisor(degree) {
    var res = [];
    for (var i = 0; i < degree - 1; i++) res.push(0);
    res.push(1);
    var root = 1;
    for (var k = 0; k < degree; k++) {
      for (var j = 0; j < res.length; j++) {
        res[j] = gfMul(res[j], root);
        if (j + 1 < res.length) res[j] ^= res[j + 1];
      }
      root = gfMul(root, 2);
    }
    return res;
  }
  function rsRemainder(data, divisor) {
    var res = divisor.map(function () { return 0; });
    data.forEach(function (b) {
      var factor = b ^ res.shift();
      res.push(0);
      divisor.forEach(function (coef, i) { res[i] ^= gfMul(coef, factor); });
    });
    return res;
  }

  function addEccAndInterleave(data, ver) {
    var nb = NUM_BLOCKS[ver], eccLen = ECC_PER_BLOCK[ver];
    var raw = Math.floor(numRawDataModules(ver) / 8);
    var numShort = nb - raw % nb, shortLen = Math.floor(raw / nb);
    var blocks = [], div = rsDivisor(eccLen);
    for (var i = 0, k = 0; i < nb; i++) {
      var dat = data.slice(k, k + shortLen - eccLen + (i < numShort ? 0 : 1));
      k += dat.length;
      var ecc = rsRemainder(dat, div);
      if (i < numShort) dat.push(0);
      blocks.push(dat.concat(ecc));
    }
    var out = [];
    for (var x = 0; x < blocks[0].length; x++) {
      blocks.forEach(function (block, j) {
        if (x !== shortLen - eccLen || j >= numShort) out.push(block[x]);
      });
    }
    return out;
  }

  function alignPositions(ver, size) {
    if (ver === 1) return [];
    var n = Math.floor(ver / 7) + 2;
    var step = ver === 32 ? 26 : Math.ceil((ver * 4 + 4) / (n * 2 - 2)) * 2;
    var res = [6];
    for (var pos = size - 7; res.length < n; pos -= step) res.splice(1, 0, pos);
    return res;
  }

  function encode(text) {
    var bytes = utf8(text), ver, capBits = 0;
    for (ver = 1; ver <= 40; ver++) {
      capBits = numDataCodewords(ver) * 8;
      if (4 + (ver <= 9 ? 8 : 16) + bytes.length * 8 <= capBits) break;
    }
    if (ver > 40) throw new Error('Dữ liệu quá dài cho mã QR');

    var bits = [];
    function put(val, len) { for (var i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1); }
    put(4, 4);
    put(bytes.length, ver <= 9 ? 8 : 16);
    bytes.forEach(function (b) { put(b, 8); });
    put(0, Math.min(4, capBits - bits.length));
    put(0, (8 - bits.length % 8) % 8);
    for (var pad = 0xEC; bits.length < capBits; pad ^= 0xEC ^ 0x11) put(pad, 8);
    var data = [];
    for (var i = 0; i < bits.length; i += 8) {
      var v = 0;
      for (var j = 0; j < 8; j++) v = (v << 1) | bits[i + j];
      data.push(v);
    }
    var codewords = addEccAndInterleave(data, ver);

    var size = ver * 4 + 17, mod = [], fn = [];
    for (var y = 0; y < size; y++) { mod.push(new Array(size).fill(false)); fn.push(new Array(size).fill(false)); }
    function setFn(x, y2, dark) { mod[y2][x] = dark; fn[y2][x] = true; }

    for (var t = 0; t < size; t++) { setFn(6, t, t % 2 === 0); setFn(t, 6, t % 2 === 0); }
    function finder(cx, cy) {
      for (var dy = -4; dy <= 4; dy++) for (var dx = -4; dx <= 4; dx++) {
        var d = Math.max(Math.abs(dx), Math.abs(dy)), xx = cx + dx, yy = cy + dy;
        if (xx >= 0 && xx < size && yy >= 0 && yy < size) setFn(xx, yy, d !== 2 && d !== 4);
      }
    }
    finder(3, 3); finder(size - 4, 3); finder(3, size - 4);
    var ap = alignPositions(ver, size), na = ap.length;
    for (var a = 0; a < na; a++) for (var b2 = 0; b2 < na; b2++) {
      if ((a === 0 && b2 === 0) || (a === 0 && b2 === na - 1) || (a === na - 1 && b2 === 0)) continue;
      for (var dy2 = -2; dy2 <= 2; dy2++) for (var dx2 = -2; dx2 <= 2; dx2++) setFn(ap[a] + dx2, ap[b2] + dy2, Math.max(Math.abs(dx2), Math.abs(dy2)) !== 1);
    }
    function bit(x, i) { return ((x >>> i) & 1) !== 0; }
    function formatBits(mask) {
      var d = (0 << 3) | mask, rem = d;               // mức M có mã 0
      for (var i2 = 0; i2 < 10; i2++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
      var bs = ((d << 10) | rem) ^ 0x5412;
      for (var k = 0; k <= 5; k++) setFn(8, k, bit(bs, k));
      setFn(8, 7, bit(bs, 6)); setFn(8, 8, bit(bs, 7)); setFn(7, 8, bit(bs, 8));
      for (var k2 = 9; k2 < 15; k2++) setFn(14 - k2, 8, bit(bs, k2));
      for (var k3 = 0; k3 < 8; k3++) setFn(size - 1 - k3, 8, bit(bs, k3));
      for (var k4 = 8; k4 < 15; k4++) setFn(8, size - 15 + k4, bit(bs, k4));
      setFn(8, size - 8, true);
    }
    formatBits(0);
    if (ver >= 7) {
      var rem = ver;
      for (var q = 0; q < 12; q++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25);
      var vb = (ver << 12) | rem;
      for (var m = 0; m < 18; m++) {
        var col = bit(vb, m), aa = size - 11 + m % 3, bb = Math.floor(m / 3);
        setFn(aa, bb, col); setFn(bb, aa, col);
      }
    }

    // đặt codeword theo đường zigzag
    var bi = 0;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      for (var vert = 0; vert < size; vert++) for (var jj = 0; jj < 2; jj++) {
        var x2 = right - jj, upward = ((right + 1) & 2) === 0, y2 = upward ? size - 1 - vert : vert;
        if (!fn[y2][x2] && bi < codewords.length * 8) { mod[y2][x2] = bit(codewords[bi >>> 3], 7 - (bi & 7)); bi++; }
      }
    }

    function applyMask(mask) {
      for (var y3 = 0; y3 < size; y3++) for (var x3 = 0; x3 < size; x3++) {
        var inv;
        switch (mask) {
          case 0: inv = (x3 + y3) % 2 === 0; break;
          case 1: inv = y3 % 2 === 0; break;
          case 2: inv = x3 % 3 === 0; break;
          case 3: inv = (x3 + y3) % 3 === 0; break;
          case 4: inv = (Math.floor(x3 / 3) + Math.floor(y3 / 2)) % 2 === 0; break;
          case 5: inv = x3 * y3 % 2 + x3 * y3 % 3 === 0; break;
          case 6: inv = (x3 * y3 % 2 + x3 * y3 % 3) % 2 === 0; break;
          default: inv = ((x3 + y3) % 2 + x3 * y3 % 3) % 2 === 0;
        }
        if (!fn[y3][x3] && inv) mod[y3][x3] = !mod[y3][x3];
      }
    }
    function addHistory(run, h) { if (h[0] === 0) run += size; h.pop(); h.unshift(run); }
    function countPatterns(h) {
      var n = h[1], core = n > 0 && h[2] === n && h[3] === n * 3 && h[4] === n && h[5] === n;
      return (core && h[0] >= n * 4 && h[6] >= n ? 1 : 0) + (core && h[6] >= n * 4 && h[0] >= n ? 1 : 0);
    }
    function terminate(color, run, h) {
      if (color) { addHistory(run, h); run = 0; }
      run += size;
      addHistory(run, h);
      return countPatterns(h);
    }
    function penalty() {
      var res = 0, x4, y4;
      for (y4 = 0; y4 < size; y4++) {
        var rc = false, rx = 0, h = [0, 0, 0, 0, 0, 0, 0];
        for (x4 = 0; x4 < size; x4++) {
          if (mod[y4][x4] === rc) { rx++; if (rx === 5) res += 3; else if (rx > 5) res++; }
          else { addHistory(rx, h); if (!rc) res += countPatterns(h) * 40; rc = mod[y4][x4]; rx = 1; }
        }
        res += terminate(rc, rx, h) * 40;
      }
      for (x4 = 0; x4 < size; x4++) {
        var rc2 = false, ry = 0, h2 = [0, 0, 0, 0, 0, 0, 0];
        for (y4 = 0; y4 < size; y4++) {
          if (mod[y4][x4] === rc2) { ry++; if (ry === 5) res += 3; else if (ry > 5) res++; }
          else { addHistory(ry, h2); if (!rc2) res += countPatterns(h2) * 40; rc2 = mod[y4][x4]; ry = 1; }
        }
        res += terminate(rc2, ry, h2) * 40;
      }
      for (y4 = 0; y4 < size - 1; y4++) for (x4 = 0; x4 < size - 1; x4++) {
        var c = mod[y4][x4];
        if (c === mod[y4][x4 + 1] && c === mod[y4 + 1][x4] && c === mod[y4 + 1][x4 + 1]) res += 3;
      }
      var dark = 0;
      mod.forEach(function (row) { row.forEach(function (v) { if (v) dark++; }); });
      var total = size * size;
      res += (Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10;
      return res;
    }

    var best = 0, minPen = Infinity;
    for (var mk = 0; mk < 8; mk++) {
      applyMask(mk); formatBits(mk);
      var p = penalty();
      if (p < minPen) { best = mk; minPen = p; }
      applyMask(mk);
    }
    applyMask(best); formatBits(best);
    return { version: ver, size: size, mask: best, modules: mod };
  }

  // SVG: vùng yên tĩnh 4 module, mỗi module tối là một ô vuông trong một <path>
  function toSvg(qr, border) {
    border = border === undefined ? 4 : border;
    var d = [], s = qr.size;
    for (var y = 0; y < s; y++) for (var x = 0; x < s; x++) {
      if (qr.modules[y][x]) d.push('M' + (x + border) + ',' + (y + border) + 'h1v1h-1z');
    }
    var n = s + border * 2;
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + n + ' ' + n + '" shape-rendering="crispEdges">' +
      '<rect width="100%" height="100%" fill="#fff"/><path d="' + d.join('') + '" fill="#000"/></svg>';
  }
  return { encode: encode, toSvg: toSvg };
})();

(function () {
  var D = JSON.parse(document.getElementById('data').textContent);
  document.getElementById('t').textContent = D.title;
  document.getElementById('meta').textContent = D.machine + ' - ' + D.when;
  var a = document.getElementById('u');
  a.textContent = D.url; a.href = D.url;
  try { document.getElementById('qr').innerHTML = Qr.toSvg(Qr.encode(D.url), 4); }
  catch (e) { document.getElementById('qr').textContent = 'Không tạo được QR: ' + e.message; }
  var b = document.getElementById('copy');
  b.addEventListener('click', function () {
    function done() { var t = b.textContent; b.textContent = 'Đã chép \u2713'; setTimeout(function () { b.textContent = t; }, 1200); }
    function fallback() {
      var ta = document.createElement('textarea'); ta.value = D.url; ta.style.position = 'fixed'; ta.style.opacity = '0';
      document.body.appendChild(ta); ta.select();
      try { document.execCommand('copy'); done(); } catch (e) { window.prompt('Sao chép (Ctrl+C):', D.url); }
      document.body.removeChild(ta);
    }
    if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(D.url).then(done, fallback); else fallback();
  });
})();
</script>
</body>
</html>
'@

function Get-SafeName([string]$s) {
    $r = $s -replace '[^A-Za-z0-9._-]', '_'
    if (-not $r) { return 'unknown' }
    return $r
}

# POST multipart tới <endpoint>/api/upload (trường file_0 + path_0). Trả về link của file đã upload.
function Send-Report([string]$file, [string]$endpoint, [string]$remotePath) {
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromMinutes(5)
    $form = New-Object System.Net.Http.MultipartFormDataContent
    try {
        $bytes = [IO.File]::ReadAllBytes($file)
        $part = New-Object System.Net.Http.ByteArrayContent -ArgumentList (, $bytes)
        $part.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue('text/html')
        $form.Add($part, 'file_0', [IO.Path]::GetFileName($file))
        $form.Add((New-Object System.Net.Http.StringContent($remotePath)), 'path_0')
        $resp = $client.PostAsync($endpoint.TrimEnd('/') + '/api/upload', $form).GetAwaiter().GetResult()
        $text = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) { throw ('máy chủ trả về ' + [int]$resp.StatusCode + ': ' + $text) }
        $url = [string]((ConvertFrom-Json $text).files[0].url)
        if (-not $url.StartsWith('https://')) { throw ('phản hồi không có link hợp lệ: ' + $text) }
        return $url
    } finally {
        $form.Dispose()
        $client.Dispose()
    }
}

function Build-QrPage([string]$url, [string]$title, [string]$machine, [string]$when) {
    $json = '{"url":' + (ConvertTo-JsStr $url) + ',"title":' + (ConvertTo-JsStr $title) + ',"machine":' + (ConvertTo-JsStr $machine) + ',"when":' + (ConvertTo-JsStr $when) + '}'
    return $QrPage.Replace('__TITLE__', (Get-Html $title)).Replace('__DATA__', $json)
}

# ---------------------------------------------------------------- main
if (-not $StateDir) {
    $base = [Environment]::GetFolderPath('LocalApplicationData')
    if (-not $base) { $base = [IO.Path]::GetTempPath() }
    $StateDir = Join-Path $base 'Mornintor'
}
$dataDir = Join-Path $StateDir 'data'
$reportDir = Join-Path $StateDir 'reports'

if (-not $Clean -and ($DryRun -or $Yes -or $NoScan -or $CleanItems)) {
    throw '-DryRun, -Yes, -NoScan và -CleanItems chỉ dùng cùng -Clean.'
}

# namespace mới mỗi lần chạy: chạy lại trong cùng cửa sổ PowerShell không bị kẹt kiểu C# cũ của lần trước
$ns = 'Mornintor' + [Guid]::NewGuid().ToString('N')
try {
    Add-Type -TypeDefinition $ScannerSource.Replace('namespace Mornintor', 'namespace ' + $ns) -Language CSharp
} catch {
    throw ('Không biên dịch được bộ quét C# (Add-Type bị chặn bởi chính sách bảo mật?): ' + $_.Exception.Message)
}
$ScanType = ($ns + '.Scan') -as [type]
$CleanerType = ($ns + '.Cleaner') -as [type]

# dọn dẹp chạy TRƯỚC khi quét: report và snapshot phản ánh trạng thái sau khi dọn
$cleanResult = $null
if ($Clean) {
    $cleanResult = Invoke-Clean (Resolve-CleanKeys $CleanItems) $DryRun.IsPresent $Yes.IsPresent
}

$runDate = Get-Date
$new = $null
$old = $null
if (-not $NoScan) {
    # vùng quét
    $extraFiles = @()
    if ($Path) {
        $roots = @($Path | ForEach-Object { Resolve-Root $_ })
    } else {
        $sysDrive = $env:SystemDrive
        if (-not $sysDrive) { $sysDrive = 'C:' }
        $candidates = @("$sysDrive\Users", $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)},
                        (Join-Path $env:SystemRoot 'Temp'), (Join-Path $env:SystemRoot 'SoftwareDistribution'),
                        (Join-Path $env:SystemRoot 'Installer'), (Join-Path $env:SystemRoot 'Logs'), (Join-Path $env:SystemRoot 'Panther'))
        # các thư mục ở gốc ổ đĩa ngoài mấy thư mục hệ thống (vd. C:\actions-runner, C:\hostedtoolcache, C:\temp)
        $skipTop = @('Windows', 'Users', 'ProgramData', 'Program Files', 'Program Files (x86)', 'System Volume Information', 'Recovery',
                     'Config.Msi', 'PerfLogs', 'Documents and Settings', '$Recycle.Bin', '$WinREAgent', '$Windows.~BT', '$Windows.~WS', '$GetCurrent', '$SysReset')
        try {
            foreach ($d in [IO.Directory]::GetDirectories("$sysDrive\")) {
                if ($skipTop -contains [IO.Path]::GetFileName($d)) { continue }
                if (([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $candidates += $d
            }
        } catch { }
        if (Test-Admin) { $candidates += ($sysDrive + '\$Recycle.Bin') }
        $roots = @($candidates | Where-Object { $_ -and [IO.Directory]::Exists($_) } | ForEach-Object { Resolve-Root $_ } | Select-Object -Unique)
        # file lớn nằm ở gốc ổ đĩa mà bộ quét thư mục không thấy
        $extraFiles = @('pagefile.sys', 'hiberfil.sys', 'swapfile.sys' | ForEach-Object { "$sysDrive\$_" } | Where-Object { [IO.File]::Exists($_) })
    }
    foreach ($r in $roots) {
        if (-not [IO.Directory]::Exists($r)) { throw "Không thấy thư mục: $r" }
    }
    # vùng nằm trong vùng khác (hoặc trùng) thì bỏ, nếu không file bị đếm đôi
    $kept = @()
    foreach ($r in $roots) {
        $nested = $false
        foreach ($o in $roots) {
            if ($o -ne $r -and (Test-UnderRoot $r ([string[]]@($o)))) { $nested = $true }
        }
        if (-not $nested -and ($kept -notcontains $r)) { $kept += $r }
    }
    $roots = $kept
    if ($roots.Count -eq 0) { throw 'Không có vùng quét nào. Dùng -Path để chỉ định thư mục hoặc ổ đĩa.' }

    Write-Host ('Mornintor: quét ' + ($roots -join ', '))
    $started = Get-Date
    $rootArr = [string[]]$roots
    $scan = $ScanType::new($rootArr, [long]($KeepMinKb * 1024), [long]($FileMinKb * 1024), $Workers)
    $scan.Start()
    Wait-Scan $scan 'Mornintor - đang quét'
    if ($scan.Error) { throw ('Quét lỗi: ' + $scan.Error) }
    $scanSeconds = [int][math]::Round(((Get-Date) - $started).TotalSeconds)

    # axios: gom từ lần quét chính, rồi quét thêm các ổ cố định khác (chỉ để tìm package, không tính vào báo cáo dung lượng)
    $allPkgs = New-Object 'System.Collections.Generic.List[object]'
    $seenPkg = @{}
    foreach ($pk in $scan.Packages) {
        $pkgKey = $pk[0] + '|' + $pk[1]
        if (-not $seenPkg.ContainsKey($pkgKey)) { $seenPkg[$pkgKey] = 1; $allPkgs.Add($pk) }
    }
    $pkgDrives = @()
    if (-not $Path -and -not $NoOtherDrives) {
        $others = @()
        foreach ($drv in [IO.DriveInfo]::GetDrives()) {
            if ($drv.DriveType -eq [IO.DriveType]::Fixed -and $drv.IsReady -and ($drv.Name -ne ($sysDrive + '\'))) { $others += $drv.Name }
        }
        if ($others.Count -gt 0) {
            Write-Host ('Mornintor: quét thêm ổ ' + ($others -join ', ') + ' để tìm axios (không tính vào báo cáo dung lượng; bỏ bằng -NoOtherDrives)')
            $scan2 = $ScanType::new([string[]]$others, [long]::MaxValue, [long]::MaxValue, $Workers)
            $scan2.Start()
            Wait-Scan $scan2 'Mornintor - tìm axios ở ổ khác'
            if ($scan2.Error) {
                Write-Warning ('Quét ổ khác lỗi: ' + $scan2.Error)
            } else {
                foreach ($pk in $scan2.Packages) {
                    $pkgKey = $pk[0] + '|' + $pk[1]
                    if (-not $seenPkg.ContainsKey($pkgKey)) { $seenPkg[$pkgKey] = 1; $allPkgs.Add($pk) }
                }
                $pkgDrives = $others
            }
        }
    }
    $axiosIoc = @(Test-AxiosIoc)
    # node_modules có axios đã bị xoá lúc dọn: gộp thông tin đọc được TRƯỚC khi xoá, để report không báo "sạch" nhầm
    if ($cleanResult -and -not $cleanResult.DryRun) {
        foreach ($cres in $cleanResult.Results) {
            foreach ($pe in $cres.Axios) {
                $pkgKey = $pe[0] + '|' + $pe[1]
                if (-not $seenPkg.ContainsKey($pkgKey)) { $seenPkg[$pkgKey] = 1; $allPkgs.Add($pe) }
            }
            foreach ($qe in $cres.AxiosIoc) { $axiosIoc += $qe }
        }
    }

    # kết quả của bộ quét -> bảng KB (thư mục: KB, số file, mtime; file lớn: KB, mtime)
    $dirs = @{}
    foreach ($kv in $scan.Dirs.GetEnumerator()) {
        $nd = $kv.Value
        $dirs[$kv.Key] = [long[]]@([math]::Floor([double]$nd.Bytes / 1024), $nd.Files, $nd.Newest)
    }
    $files = @{}
    foreach ($bf in @($scan.BigFiles | Sort-Object -Property Bytes -Descending | Select-Object -First $MaxFiles)) {
        $files[$bf.FullPath] = [long[]]@([math]::Floor([double]$bf.Bytes / 1024), $bf.Mtime)
    }
    $extRows = @()
    foreach ($kv in @($scan.Exts.GetEnumerator() | Sort-Object { $_.Value[0] } -Descending | Select-Object -First 200)) {
        $extRows += , @($kv.Key.ToLowerInvariant(), [long][math]::Floor([double]$kv.Value[0] / 1024), [long]$kv.Value[1])
    }
    # quá $MaxFiles file lớn thì chỉ giữ các file lớn nhất: ngưỡng thực tế cao hơn -FileMinMB, ghi đúng để so sánh không báo nhầm "mới/đã xoá"
    $fileMinEff = $FileMinKb
    if ($scan.BigFiles.Count -gt $MaxFiles -and $files.Count -gt 0) {
        $minKept = ($files.Values | ForEach-Object { $_[0] } | Measure-Object -Minimum).Minimum
        $fileMinEff = [long][math]::Max([double]$FileMinKb, [double]$minKept + 1)
    }
    $allRoots = @($roots)
    $fileRoots = @()
    foreach ($f in $extraFiles) {
        try {
            $dirs[$f] = [long[]]@([math]::Floor([double](New-Object System.IO.FileInfo($f)).Length / 1024), 1, 0)
            $allRoots += $f
            $fileRoots += $f
        } catch { }
    }

    $drive = [IO.Path]::GetPathRoot($roots[0])
    $di = New-Object -TypeName System.IO.DriveInfo -ArgumentList $drive
    $totalKb = [long][math]::Floor($di.TotalSize / 1024)
    $freeKb = [long][math]::Floor($di.AvailableFreeSpace / 1024)

    $new = [pscustomobject]@{
        Date      = $started.ToString('yyyy-MM-dd', $inv)
        Time      = $started.ToString('s', $inv)
        Started   = $started
        Seconds   = $scanSeconds
        Drive     = $drive
        TotalKb   = $totalKb
        FreeKb    = $freeKb
        UsedKb    = $totalKb - $freeKb
        Roots     = [string[]]$allRoots
        FileRoots = [string[]]$fileRoots
        Dirs      = $dirs
        Files     = $files
        Exts      = $extRows
        Denied    = [string[]]@($scan.Denied | Sort-Object -Unique)
        ScanDirs  = $scan.DirCount
        ScanFiles = $scan.FileCount
        KeepMinKb = $KeepMinKb
        FileMinKb = $fileMinEff
        Packages  = $allPkgs
        PkgDrives = [string[]]$pkgDrives
        AxiosIoc  = [string[]]$axiosIoc
    }

    # snapshot để so sánh (đọc trước khi ghi đè snapshot của hôm nay)
    $dates = @(Get-SnapshotDates $dataDir)
    $oldDate = $null
    if ($Vs) {
        if ($dates -notcontains $Vs) { throw "Không có snapshot ngày $Vs trong $dataDir (có: $($dates -join ', '))" }
        $oldDate = $Vs
    } else {
        $before = @($dates | Where-Object { [string]::CompareOrdinal($_, $new.Date) -lt 0 })
        if ($before.Count -gt 0) { $oldDate = $before[$before.Count - 1] }
    }
    if ($oldDate) { $old = Read-Snapshot (Join-Path $dataDir ($oldDate + '.tsv')) $oldDate }
}

if ($NoScan) {
    if (-not $cleanResult) {
        Write-Host 'Không dọn gì nên không có report.'
        return
    }
    $html = Build-CleanOnlyHtml $cleanResult $runDate
    $reportName = 'clean-' + $runDate.ToString('yyyy-MM-dd', $inv) + '.html'
} else {
    $html = Build-Report $new $old $cleanResult
    $reportName = $new.Date + '.html'
}

# file HTML: mặc định <StateDir>\reports\<ngày>.html (kèm latest.html), -Out để chọn chỗ khác
$utf8 = New-Object System.Text.UTF8Encoding($false)
if ($Out) {
    $outFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
} else {
    $outFile = Join-Path $reportDir $reportName
}
New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($outFile)) | Out-Null
[IO.File]::WriteAllText($outFile, $html, $utf8)
if (-not $Out -and -not $NoScan) { [IO.File]::WriteAllText((Join-Path $reportDir 'latest.html'), $html, $utf8) }

if ($new -and -not $NoSave) {
    New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
    Save-Snapshot $new (Join-Path $dataDir ($new.Date + '.tsv'))
    $cutoff = (Get-Date).AddDays(-$RetentionDays).ToString('yyyy-MM-dd', $inv)
    foreach ($d in $dates) {
        if ([string]::CompareOrdinal($d, $cutoff) -lt 0) { Remove-Item -LiteralPath (Join-Path $dataDir ($d + '.tsv')) -ErrorAction SilentlyContinue }
    }
}

if ($new) {
    Write-Host ('Quét {0:N0} thư mục, {1:N0} file trong {2} giây' -f $new.ScanDirs, $new.ScanFiles, $new.Seconds)
    $axN = 0
    $axBad = 0
    $axOld = 0
    $axMachine = $env:COMPUTERNAME
    $axCsv = New-Object 'System.Collections.Generic.List[string]'
    $axCsv.Add('Máy,Phiên bản axios,Trạng thái,Đường dẫn tới axios')
    foreach ($pk in $new.Packages) {
        $axState = 'đã vá'
        if ($pk[0] -eq 'plain-crypto-js') {
            $axBad++
            $axState = 'BỊ CÀI MÃ ĐỘC (package độc plain-crypto-js)'
        } else {
            $axN++
            if ($AxiosBad -contains $pk[2]) {
                $axBad++
                $axState = 'BỊ CÀI MÃ ĐỘC'
            } else {
                try {
                    $vv = [version]($pk[2] -replace '[-+].*$', '')
                    $majorKey = '1'
                    if ($vv.Major -eq 0) { $majorKey = '0' }
                    if ($vv -lt [version]$AxiosMinSafe[$majorKey]) { $axOld++; $axState = 'cần nâng' }
                } catch { $axState = 'không rõ' }
            }
        }
        if ($pk.Count -gt 3 -and $pk[3] -eq 'removed') { $axState += ' (node_modules đã xoá lúc dọn)' }
        $axCsv.Add('"' + $axMachine + '","' + $pk[2] + '","' + $axState + '","' + $pk[1].Replace('"', '""') + '"')
    }
    Write-Host ('axios (máy {0}): {1} bản, cần nâng {2}, bị cài mã độc {3}, dấu vết RAT {4}' -f $axMachine, $axN, $axOld, $axBad, @($new.AxiosIoc).Count)
    if ($axCsv.Count -gt 1) {
        $axCsvFile = Join-Path $reportDir ('axios-' + (Get-SafeName $axMachine) + '-' + $new.Date + '.csv')
        try {
            New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
            [IO.File]::WriteAllLines($axCsvFile, $axCsv, (New-Object System.Text.UTF8Encoding($true)))
            Write-Host ('axios CSV (máy, phiên bản, đường dẫn): ' + $axCsvFile)
        } catch {
            Write-Warning ('Không ghi được file CSV axios: ' + $_.Exception.Message)
        }
    }
    if ($axBad -gt 0 -or @($new.AxiosIoc).Count -gt 0) { Write-Warning 'CÓ DẤU HIỆU axios bị cài mã độc: xem tab axios trong report và xử lý như máy đã bị xâm nhập.' }
    Write-Host ('Trống {0} / {1} ({2})' -f (Format-Kb $new.FreeKb), (Format-Kb $new.TotalKb), $new.Drive)
    if ($old) {
        Write-Host ('So với {0}: trống {1}, đã dùng {2}' -f $old.Date, (Format-DeltaKb ($new.FreeKb - $old.FreeKb)), (Format-DeltaKb ($new.UsedKb - $old.UsedKb)))
    }
}
Write-Host ('Report HTML: ' + $outFile)
if ($new -and -not $NoSave) { Write-Host ('Snapshot: ' + $dataDir) }

$qrFile = $null
if ($Upload) {
    try {
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HHmm', $inv)
        $machine = Get-SafeName $env:COMPUTERNAME
        Write-Host 'Đang upload report...'
        $uploadedUrl = Send-Report $outFile $UploadUrl ('mornintor/' + $machine + '/' + $stamp + '.html')
        Write-Host ('Report đã upload: ' + $uploadedUrl)
        $qrFile = Join-Path ([IO.Path]::GetDirectoryName($outFile)) ('qr-' + $stamp + '.html')
        $qrTitle = 'Report ổ đĩa - ' + $runDate.ToString('yyyy-MM-dd', $inv)
        [IO.File]::WriteAllText($qrFile, (Build-QrPage $uploadedUrl $qrTitle $machine ((Get-Date).ToString('yyyy-MM-dd HH:mm', $inv))), $utf8)
        Write-Host ('Trang QR (quét bằng điện thoại): ' + $qrFile)
    } catch {
        $qrFile = $null
        Write-Warning ('Không upload được report: ' + $_.Exception.Message)
    }
}

if ($Open) {
    # ưu tiên Chrome, không thấy thì mở bằng trình duyệt mặc định
    $candidates = @()
    foreach ($hive in 'HKLM', 'HKCU') {
        $v = (Get-ItemProperty -Path ($hive + ':\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe') -ErrorAction SilentlyContinue).'(default)'
        if ($v) { $candidates += $v }
    }
    $candidates += "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    $chrome = $candidates | Where-Object { $_ -and [IO.File]::Exists($_) } | Select-Object -First 1
    # trang QR mở sau cùng để tab QR hiện lên trên
    $targets = @($outFile)
    if ($qrFile) { $targets += $qrFile }
    if (-not $chrome) { Write-Warning 'Không thấy Chrome, mở bằng trình duyệt mặc định.' }
    foreach ($t in $targets) {
        try {
            if ($chrome) {
                Start-Process -FilePath $chrome -ArgumentList ('"' + $t + '"')
            } else {
                Start-Process -FilePath $t
            }
            Start-Sleep -Milliseconds 700
        } catch {
            Write-Warning ('Không mở được trình duyệt: ' + $_.Exception.Message)
        }
    }
}
Write-Output $outFile
