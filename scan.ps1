<#
.SYNOPSIS
  Mornintor cho Windows: quét dung lượng ổ đĩa, so với lần quét trước và chỉ ra chính xác thư mục nào tăng hay giảm.

.DESCRIPTION
  Không cài đặt gì, chỉ chạy script này từ link raw trên git (xem README.md):

    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.ps1)))

  Kết quả là 1 file HTML tự chứa (mặc định %LOCALAPPDATA%\Mornintor\reports\<ngày>.html, đường dẫn được in ra cuối cùng).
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
  Mục khác phải gọi tên: devcache (cache Selenium/Puppeteer, lần chạy sau phải tải lại), hibernate (tắt Hibernate, xoá hiberfil.sys). 'all' = tất cả.
  Mục wu và hibernate cần PowerShell chạy bằng quyền Administrator.

.PARAMETER DryRun
  Chỉ đo và liệt kê dung lượng sẽ giải phóng, không xoá gì (dùng cùng -Clean).

.PARAMETER Yes
  Không hỏi xác nhận (dùng cùng -Clean, cho chạy không tương tác).

.PARAMETER NoScan
  Chỉ dọn, bỏ qua bước quét ổ đĩa (nhanh). Report chỉ có mục "Đã dọn" (dùng cùng -Clean).

.PARAMETER ShowMinMB
  Chỉ hiển thị thay đổi từ mức này trở lên (MB).

.PARAMETER KeepMinMB
  Chỉ lưu thư mục từ mức này trở lên vào snapshot (MB).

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
    [double]$ShowMinMB = 50,
    [double]$KeepMinMB = 10,
    [int]$Workers = 8
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

$inv = [Globalization.CultureInfo]::InvariantCulture
$ShowMinKb = [long]($ShowMinMB * 1024)
$KeepMinKb = [long]($KeepMinMB * 1024)
$MaxChildren = 8         # số thư mục con tối đa mỗi nhánh trong cây
$RetentionDays = 90
$WarnFreeGb = 30         # cảnh báo nếu ổ trống dưới mức này
$WarnDropGb = 5          # cảnh báo nếu giảm hơn mức này so với lần trước
$LargeMinKb = 1024 * 1024
$LargeDepth = 4          # số cấp hiển thị (sau khi gộp chuỗi 1 nhánh)
$HomeDir = [Environment]::GetFolderPath('UserProfile')

# (regex, giải thích / gợi ý dọn) - khớp mẫu đầu tiên
$Hints = @(
    @('\$Recycle\.Bin', 'Thùng rác - Empty Recycle Bin'),
    @('[\\/]pagefile\.sys$|[\\/]swapfile\.sys$', 'Pagefile - Windows tự quản lý, chỉnh ở System Properties > Advanced > Performance'),
    @('[\\/]hiberfil\.sys$', 'Hibernate - `powercfg /h off` nếu không dùng'),
    @('[\\/]SoftwareDistribution', 'Cache Windows Update - Disk Cleanup > Windows Update Cleanup'),
    @('[\\/]ProgramData[\\/]Package Cache', 'Package cache của installer (Visual Studio, runtime) - không nên xoá tay'),
    @('[\\/]Docker[\\/]wsl|[\\/]\.docker|[\\/]Docker$', 'Docker Desktop/WSL - `docker system prune -a`, thu nhỏ ext4.vhdx'),
    @('[\\/]Packages[\\/]CanonicalGroupLimited|[\\/]AppData[\\/]Local[\\/]wsl', 'WSL distro - `wsl --list -v`, xoá distro không dùng'),
    @('[\\/]node_modules', 'node_modules - xoá ở project không dùng (npx npkill)'),
    @('[\\/]npm-cache|[\\/]AppData[\\/]Roaming[\\/]npm|[\\/]\.npm|[\\/]\.yarn|[\\/]AppData[\\/]Local[\\/](Yarn|pnpm)|[\\/]\.pnpm-store|[\\/]\.bun', 'Cache package JS - `npm cache clean --force` / `pnpm store prune`'),
    @('[\\/]\.nuget|[\\/]NuGet|[\\/]\.gradle|[\\/]\.m2|[\\/]\.cargo|[\\/]go[\\/]pkg|[\\/]\.pub-cache', 'Cache build/dependency - xoá được, sẽ tải lại (`dotnet nuget locals all --clear`)'),
    @('[\\/]\.ollama|[\\/]ollama|[\\/]huggingface|[\\/]\.cache[\\/](lm-studio|torch)|[\\/]\.lmstudio', 'Model AI - xoá model không dùng'),
    @('[\\/]CrashDumps|[\\/]Minidump|[\\/]Windows Error Reporting|[\\/]WER', 'Crash dump - xoá được'),
    @('[\\/]Windows[\\/]Temp|[\\/]AppData[\\/]Local[\\/]Temp', 'Temp - xoá được (đóng ứng dụng trước)'),
    @('[\\/]Microsoft[\\/]VisualStudio|[\\/]Microsoft Visual Studio|[\\/]\.vs$', 'Visual Studio - cache/component, dọn bằng Visual Studio Installer'),
    @('[\\/]AppData[\\/](Local|Roaming)[\\/](Code|Cursor)[\\/]', 'VS Code/Cursor - CachedData, workspaceStorage xoá được'),
    @('[\\/]AppData[\\/].*[\\/](Google[\\/]Chrome|Microsoft[\\/]Edge|BraveSoftware|Mozilla[\\/]Firefox)([\\/]|$)', 'Dữ liệu trình duyệt - clear cache/profile cũ'),
    @('[\\/]Slack|[\\/]Microsoft[\\/]Teams|[\\/]Packages[\\/].*Teams|[\\/]discord|[\\/]Zoom', 'Cache chat/meeting app - clear cache trong app'),
    @('[\\/]OneDrive', 'OneDrive - chuột phải > Free up space để chuyển sang online-only'),
    @('[\\/]Downloads', 'Downloads - kiểm tra file tải về'),
    @('[\\/]\.cache|[\\/]Caches?$|[\\/]Cache$', 'Cache ứng dụng - thường xoá được'),
    @('[\\/]Logs?$|[\\/]Logs?[\\/]', 'Log - xoá được')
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
    public class Scan
    {
        const int SplitDepth = 4;   // tách song song tới độ sâu này, sâu hơn thì quét tuần tự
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

        readonly string[] roots;
        readonly long keepMinBytes;
        readonly int workers;
        // trên Windows dùng \\?\ để đi qua đường dẫn dài hơn 260 ký tự (node_modules)
        readonly string prefix = Path.DirectorySeparatorChar == '\\' ? @"\\?\" : "";

        public readonly ConcurrentDictionary<string, long> Dirs = new ConcurrentDictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        public readonly ConcurrentBag<string> Denied = new ConcurrentBag<string>();
        public long DirCount;
        public long FileCount;
        public volatile string Current = "";
        public volatile bool Done;
        public volatile bool Cancel;
        public string Error;

        public Scan(string[] roots, long keepMinBytes, int workers)
        {
            this.roots = roots;
            this.keepMinBytes = keepMinBytes;
            this.workers = workers < 1 ? 1 : workers;
        }

        public void Start()
        {
            Task.Factory.StartNew(new Action(Run), TaskCreationOptions.LongRunning);
        }

        void Run()
        {
            try
            {
                Parallel.ForEach(roots, new ParallelOptions { MaxDegreeOfParallelism = workers },
                    root => { Walk(prefix + root, 0); });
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

        // Trả về tổng số byte của thư mục. Thư mục >= keepMinBytes (và root) được ghi vào Dirs.
        long Walk(string dir, int depth)
        {
            if (Cancel) return 0;
            Interlocked.Increment(ref DirCount);
            if (depth <= 3) Current = Key(dir);
            long total = 0;
            long files = 0;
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
                    }
                    else if ((a & CloudOnly) == 0)
                    {
                        files++;
                        try { total += ((FileInfo)e).Length; }
                        catch (IOException) { }
                    }
                }
            }
            catch (UnauthorizedAccessException) { Denied.Add(Key(dir)); }
            catch (System.Security.SecurityException) { Denied.Add(Key(dir)); }
            catch (IOException) { }   // thư mục biến mất giữa chừng, đường dẫn quá dài...

            Interlocked.Add(ref FileCount, files);

            if (depth < SplitDepth && subs.Count > 1)
            {
                long[] sizes = new long[subs.Count];
                Parallel.For(0, subs.Count, new ParallelOptions { MaxDegreeOfParallelism = workers },
                    idx => { sizes[idx] = Walk(subs[idx], depth + 1); });
                for (int j = 0; j < sizes.Length; j++) total += sizes[j];
            }
            else
            {
                foreach (string s in subs) total += Walk(s, depth + 1);
            }

            if (total >= keepMinBytes || depth == 0) Dirs[Key(dir)] = total;
            return total;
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
            DateTime dirTime = Directory.GetLastWriteTime(dir);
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

function Get-Pretty([string]$p) {
    if ($HomeDir -and ($p -eq $HomeDir -or $p.StartsWith($HomeDir + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase))) {
        return '~' + $p.Substring($HomeDir.Length)
    }
    return $p
}

function Get-Hint([string]$p) {
    foreach ($h in $Hints) {
        if ($p -match $h[0]) { return $h[1] }
    }
    return ''
}

function Resolve-Root([string]$p) {
    $full = [IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p))
    $root = [IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) { $full = $full.TrimEnd([char[]]'\/') }
    return $full
}

function Test-SameDrive([string]$p, [string]$drive) {
    return ([IO.Path]::GetPathRoot($p) -ieq $drive)
}

function Add-Child($map, [string]$parent, [string]$child) {
    if (-not $map.ContainsKey($parent)) { $map[$parent] = New-Object 'System.Collections.Generic.List[string]' }
    $map[$parent].Add($child)
}

# ---------------------------------------------------------------- snapshot (TSV: dòng '#key=value' rồi 'KB<tab>đường dẫn')
function Get-SnapshotDates([string]$dataDir) {
    if (-not (Test-Path -LiteralPath $dataDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dataDir -Filter '*.tsv' | ForEach-Object { $_.BaseName } | Sort-Object)
}

function Save-Snapshot($snap, [string]$file) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('#mornintor-win=1')
    $lines.Add('#time=' + $snap.Time)
    $lines.Add('#seconds=' + $snap.Seconds)
    $lines.Add('#drive=' + $snap.Drive)
    $lines.Add('#total_kb=' + $snap.TotalKb)
    $lines.Add('#free_kb=' + $snap.FreeKb)
    $lines.Add('#used_kb=' + $snap.UsedKb)
    $lines.Add('#roots=' + ($snap.Roots -join '|'))
    foreach ($kv in $snap.Dirs.GetEnumerator()) { $lines.Add(([string]$kv.Value) + "`t" + $kv.Key) }
    [IO.File]::WriteAllLines($file, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-Snapshot([string]$file, [string]$date) {
    $dirs = @{}
    $meta = @{}
    foreach ($line in [IO.File]::ReadAllLines($file)) {
        if ($line.StartsWith('#')) {
            $i = $line.IndexOf('=')
            if ($i -gt 0) { $meta[$line.Substring(1, $i - 1)] = $line.Substring($i + 1) }
        } else {
            $i = $line.IndexOf("`t")
            if ($i -gt 0) { $dirs[$line.Substring($i + 1)] = [long]$line.Substring(0, $i) }
        }
    }
    return [pscustomobject]@{
        Date    = $date
        Time    = $meta['time']
        Seconds = [int]$meta['seconds']
        Drive   = $meta['drive']
        TotalKb = [long]$meta['total_kb']
        FreeKb  = [long]$meta['free_kb']
        UsedKb  = [long]$meta['used_kb']
        Roots   = [string[]]@($meta['roots'] -split '\|')
        Dirs    = $dirs
        Denied  = [string[]]@()
    }
}

# ---------------------------------------------------------------- so sánh 2 snapshot
function New-Diff($old, $new, [long]$minKb) {
    $d = @{}
    $children = @{}
    foreach ($p in (@($old.Dirs.Keys) + @($new.Dirs.Keys))) {
        if ($d.ContainsKey($p)) { continue }
        $o = 0L; $n = 0L
        if ($old.Dirs.ContainsKey($p)) { $o = $old.Dirs[$p] }
        if ($new.Dirs.ContainsKey($p)) { $n = $new.Dirs[$p] }
        $d[$p] = [long]($n - $o)
        $par = [IO.Path]::GetDirectoryName($p)
        if ($par -and $par -ne $p) { Add-Child $children $par $p }
    }
    return [pscustomobject]@{ Old = $old.Dirs; New = $new.Dirs; D = $d; Children = $children; MinKb = $minKb }
}

# các thư mục con có thay đổi >= ngưỡng, nhiều nhất trước
function Get-SigKids($df, [string]$p) {
    if (-not $df.Children.ContainsKey($p)) { return @() }
    return @($df.Children[$p] |
        Where-Object { $_ -ne $p -and [math]::Abs($df.D[$_]) -ge $df.MinKb } |
        Sort-Object { [math]::Abs($df.D[$_]) } -Descending)
}

function Get-SizeStr($df, [string]$p) {
    $small = '<' + (Format-Kb $KeepMinKb)
    $o = $small
    $n = $small
    if ($df.Old.ContainsKey($p)) { $o = Format-Kb ($df.Old[$p]) }
    if ($df.New.ContainsKey($p)) { $n = Format-Kb ($df.New[$p]) } elseif ($df.Old.ContainsKey($p)) { $n = $small + ' hoặc đã xoá' }
    return $o + ' → ' + $n
}

# ---------------------------------------------------------------- report HTML (1 file tự chứa, không gọi tài nguyên ngoài)
function Get-Html([string]$s) {
    return [Net.WebUtility]::HtmlEncode($s)
}

# $goodUp: tăng là tốt (vd. dung lượng trống). Mặc định tăng là xấu (thư mục phình ra).
function Get-DeltaHtml([long]$kb, [bool]$goodUp = $false) {
    $cls = 'zero'
    if ($kb -ne 0) {
        if (($kb -gt 0) -eq $goodUp) { $cls = 'good' } else { $cls = 'bad' }
    }
    return ('<span class="delta ' + $cls + '">' + (Get-Html (Format-DeltaKb $kb)) + '</span>')
}

function Get-LineHtml([string]$lead, [string]$label, [string]$size, [string]$hint) {
    $h = $lead + ' <code>' + (Get-Html $label) + '</code>'
    if ($size) { $h += ' <span class="size">' + (Get-Html $size) + '</span>' }
    if ($hint) { $h += ' <span class="hint">' + ((Get-Html $hint) -replace '`([^`]+)`', '<code>$1</code>') + '</span>' }
    return $h
}

function Add-Tree($df, [string]$p, $buf, [int]$depth, [string]$parent) {
    # gộp chuỗi thư mục chỉ có 1 nhánh con chiếm >=90% thay đổi
    while ($true) {
        $kids = @(Get-SigKids $df $p)
        if ($kids.Count -eq 1) {
            $k = $kids[0]
            $dk = $df.D[$k]
            $dp = $df.D[$p]
            if ([math]::Sign($dk) -eq [math]::Sign($dp) -and [math]::Abs($dk) -ge 0.9 * [math]::Abs($dp)) { $p = $k; continue }
        }
        break
    }
    if ($parent) { $label = $p.Substring($parent.Length).TrimStart([char[]]'\/') } else { $label = Get-Pretty $p }
    $line = Get-LineHtml (Get-DeltaHtml ($df.D[$p])) $label (Get-SizeStr $df $p) (Get-Hint $p)
    if ($kids.Count -eq 0) {
        $buf.Add('<li>' + $line + '</li>')
        return
    }
    $openAttr = ''
    if ($depth -lt 2) { $openAttr = ' open' }
    $buf.Add('<li><details' + $openAttr + '><summary>' + $line + '</summary><ul>')
    for ($i = 0; $i -lt [math]::Min($kids.Count, $MaxChildren); $i++) {
        Add-Tree $df ($kids[$i]) $buf ($depth + 1) $p
    }
    if ($kids.Count -gt $MaxChildren) {
        $rest = 0L
        foreach ($k in $kids[$MaxChildren..($kids.Count - 1)]) { $rest += $df.D[$k] }
        $buf.Add('<li class="more">... ' + ($kids.Count - $MaxChildren) + ' thư mục khác (' + (Get-DeltaHtml $rest) + ')</li>')
    }
    $buf.Add('</ul></details></li>')
}

function Add-LargestNode($new, $children, [string]$p, [int]$level, $buf, [string]$parent) {
    # gộp chuỗi thư mục chỉ có 1 nhánh con chiếm >=90% dung lượng
    while ($true) {
        $kids = @()
        if ($children.ContainsKey($p)) {
            $kids = @($children[$p] |
                Where-Object { $_ -ne $p -and $new.Dirs[$_] -ge $LargeMinKb } |
                Sort-Object { $new.Dirs[$_] } -Descending)
        }
        if ($kids.Count -eq 1 -and $new.Dirs[$kids[0]] -ge 0.9 * $new.Dirs[$p]) { $p = $kids[0]; continue }
        break
    }
    if ($parent) { $label = $p.Substring($parent.Length).TrimStart([char[]]'\/') } else { $label = Get-Pretty $p }
    $lead = '<span class="big">' + (Get-Html (Format-Kb ($new.Dirs[$p]))) + '</span>'
    $line = Get-LineHtml $lead $label '' (Get-Hint $p)
    if ($level -ge $LargeDepth) { $kids = @() }
    if ($kids.Count -eq 0) {
        $buf.Add('<li>' + $line + '</li>')
        return
    }
    $buf.Add('<li><details open><summary>' + $line + '</summary><ul>')
    foreach ($k in ($kids | Select-Object -First $MaxChildren)) { Add-LargestNode $new $children $k ($level + 1) $buf $p }
    $buf.Add('</ul></details></li>')
}

$HtmlCss = @'
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--card:#fff;--line:#e7e5e4;--code:#f5f5f4;--bad:#b91c1c;--good:#15803d;--warn-bg:#fef3c7;--warn-fg:#92400e}
@media (prefers-color-scheme:dark){:root{--bg:#171412;--fg:#f5f5f4;--muted:#a8a29e;--card:#201c1a;--line:#3a3532;--code:#2a2523;--bad:#f87171;--good:#4ade80;--warn-bg:#3b2f10;--warn-fg:#fcd34d}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,"Segoe UI",sans-serif}
main{max-width:1000px;margin:0 auto;padding:24px 16px 48px}
h1{font-size:22px;margin:0 0 4px}
h2{font-size:17px;margin:32px 0 8px;padding-bottom:6px;border-bottom:1px solid var(--line)}
code{background:var(--code);padding:1px 5px;border-radius:4px;font:13px Consolas,"Cascadia Mono",monospace;word-break:break-all}
.meta{color:var(--muted);font-size:13px;margin:4px 0}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px;margin:16px 0}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:12px 16px}
.card .k{color:var(--muted);font-size:13px}
.card .v{font-size:26px;font-weight:600}
.card .s{color:var(--muted);font-size:13px}
.warn{background:var(--warn-bg);color:var(--warn-fg);border-radius:8px;padding:8px 12px;margin:8px 0}
.note{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:8px 12px;margin:12px 0;font-size:13px}
.delta{font-weight:600;white-space:nowrap}
.delta.bad{color:var(--bad)}
.delta.good{color:var(--good)}
.delta.zero{color:var(--muted)}
.big{font-weight:600;white-space:nowrap}
.size{color:var(--muted);font-size:13px}
.hint{color:var(--muted);font-size:13px;font-style:italic}
ul{list-style:none;margin:0;padding-left:20px}
ul.tree{padding-left:0}
li{padding:2px 0}
li.more{color:var(--muted);font-size:13px}
summary{cursor:pointer}
table{border-collapse:collapse;width:100%;font-size:14px}
th,td{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}
th{color:var(--muted);font-weight:500}
'@

function Build-Html($new, $old, $cr) {
    $B = New-Object 'System.Collections.Generic.List[string]'
    $title = 'Báo cáo ổ đĩa - ' + $new.Date
    if ($old) { $title += ' (so với ' + $old.Date + ')' }
    $B.Add('<h1>' + (Get-Html $title) + '</h1>')
    $rootList = ($new.Roots | ForEach-Object { '<code>' + (Get-Html (Get-Pretty $_)) + '</code>' }) -join ', '
    $B.Add('<p class="meta">Quét lúc ' + (Get-Html $new.Time) + ' trong ' + $new.Seconds + 's (' + ('{0:N0}' -f $new.ScanDirs) + ' thư mục, ' + ('{0:N0}' -f $new.ScanFiles) + ' file). Vùng quét: ' + $rootList + '</p>')

    # tổng quan
    $total = Get-Html ('/ ' + (Format-Kb $new.TotalKb))
    $freeSub = $total
    $usedSub = $total
    if ($old) {
        $freeSub += ' &middot; ' + (Get-DeltaHtml ($new.FreeKb - $old.FreeKb) $true)
        $usedSub += ' &middot; ' + (Get-DeltaHtml ($new.UsedKb - $old.UsedKb))
    }
    $B.Add('<div class="cards">')
    $B.Add('<div class="card"><div class="k">Dung lượng trống (' + (Get-Html $new.Drive) + ')</div><div class="v">' + (Get-Html (Format-Kb $new.FreeKb)) + '</div><div class="s">' + $freeSub + '</div></div>')
    $B.Add('<div class="card"><div class="k">Đã dùng</div><div class="v">' + (Get-Html (Format-Kb $new.UsedKb)) + '</div><div class="s">' + $usedSub + '</div></div>')
    $B.Add('</div>')

    if ($new.FreeKb -lt $WarnFreeGb * 1024 * 1024) {
        $B.Add('<div class="warn">Ổ đĩa chỉ còn ' + (Get-Html (Format-Kb $new.FreeKb)) + ' trống.</div>')
    }
    if ($old -and ($old.FreeKb - $new.FreeKb) -gt $WarnDropGb * 1024 * 1024) {
        $B.Add('<div class="warn">Mất ' + (Get-Html (Format-Kb ($old.FreeKb - $new.FreeKb))) + ' dung lượng trống kể từ ' + (Get-Html $old.Date) + '.</div>')
    }

    if ($cr) { Add-CleanHtml $B $cr }

    if ($new.Denied.Count -gt 0) {
        $B.Add('<details class="note"><summary><b>' + $new.Denied.Count + ' thư mục không đọc được</b> (thư mục hệ thống hoặc của người dùng khác; chạy PowerShell bằng quyền Administrator để đọc thêm). Dung lượng của chúng nằm trong phần "không thấy".</summary><ul>')
        foreach ($p in ($new.Denied | Select-Object -First 10)) { $B.Add('<li><code>' + (Get-Html (Get-Pretty $p)) + '</code></li>') }
        if ($new.Denied.Count -gt 10) { $B.Add('<li class="more">... và ' + ($new.Denied.Count - 10) + ' thư mục khác</li>') }
        $B.Add('</ul></details>')
    }

    if ($old) {
        $df = New-Diff $old $new $ShowMinKb
        $changed = @($new.Roots | Where-Object { $df.D.ContainsKey($_) -and [math]::Abs($df.D[$_]) -ge $ShowMinKb })
        $B.Add('<h2>Thay đổi theo vùng</h2>')
        $B.Add('<p class="meta">Chỉ hiện thay đổi từ ' + (Get-Html (Format-Kb $ShowMinKb)) + ' trở lên. Đường dẫn con viết tương đối so với dòng cha; bấm vào dòng để mở/đóng nhánh.</p>')
        if ($changed.Count -gt 0) {
            $B.Add('<ul class="tree">')
            foreach ($r in ($changed | Sort-Object { [math]::Abs($df.D[$_]) } -Descending)) { Add-Tree $df $r $B 0 '' }
            $B.Add('</ul>')
        } else {
            $B.Add('<p class="meta">Không có thư mục nào thay đổi đáng kể.</p>')
        }

        $explained = 0L
        foreach ($r in $new.Roots) {
            if ($df.D.ContainsKey($r) -and (Test-SameDrive $r $new.Drive)) { $explained += $df.D[$r] }
        }
        $other = ($new.UsedKb - $old.UsedKb) - $explained
        $B.Add('<p><b>Phần không thấy trong các vùng quét:</b> ' + (Get-DeltaHtml $other) + ' <span class="meta">(System Volume Information/restore point, thư mục không đọc được, ổ khác)</span></p>')

        $hs = @($df.D.Keys | Where-Object { [math]::Abs($df.D[$_]) -ge $ShowMinKb -and @(Get-SigKids $df $_).Count -eq 0 })
        $grow = @($hs | Where-Object { $df.D[$_] -gt 0 } | Sort-Object { $df.D[$_] } -Descending | Select-Object -First 15)
        $shrink = @($hs | Where-Object { $df.D[$_] -lt 0 } | Sort-Object { $df.D[$_] } | Select-Object -First 5)
        if ($grow.Count -gt 0) {
            $B.Add('<h2>Điểm tăng cụ thể nhất</h2>')
            $B.Add('<table><thead><tr><th>Tăng</th><th>Thư mục</th><th>Kích thước</th><th>Ghi chú</th></tr></thead><tbody>')
            foreach ($p in $grow) {
                $B.Add('<tr><td>' + (Get-DeltaHtml ($df.D[$p])) + '</td><td><code>' + (Get-Html (Get-Pretty $p)) + '</code></td><td>' + (Get-Html (Get-SizeStr $df $p)) + '</td><td class="hint">' + (Get-Html (Get-Hint $p)) + '</td></tr>')
            }
            $B.Add('</tbody></table>')
        }
        if ($shrink.Count -gt 0) {
            $B.Add('<h2>Đã giảm</h2>')
            $B.Add('<table><thead><tr><th>Giảm</th><th>Thư mục</th><th>Kích thước</th></tr></thead><tbody>')
            foreach ($p in $shrink) {
                $B.Add('<tr><td>' + (Get-DeltaHtml ($df.D[$p])) + '</td><td><code>' + (Get-Html (Get-Pretty $p)) + '</code></td><td>' + (Get-Html (Get-SizeStr $df $p)) + '</td></tr>')
            }
            $B.Add('</tbody></table>')
        }
    } else {
        $B.Add('<p class="meta">Lần quét đầu tiên - chưa có dữ liệu để so sánh. Từ lần sau (cùng -StateDir) sẽ có báo cáo thay đổi.</p>')
    }

    $B.Add('<h2>Thư mục lớn nhất hiện tại (từ 1 GB)</h2>')
    $children = @{}
    foreach ($p in $new.Dirs.Keys) {
        $par = [IO.Path]::GetDirectoryName($p)
        if ($par -and $par -ne $p) { Add-Child $children $par $p }
    }
    $B.Add('<ul class="tree">')
    foreach ($r in $new.Roots) {
        if ($new.Dirs.ContainsKey($r) -and $new.Dirs[$r] -ge $LargeMinKb) { Add-LargestNode $new $children $r 0 $B '' }
    }
    $B.Add('</ul>')

    return (Get-HtmlDoc $title $B)
}

# ---------------------------------------------------------------- dọn dẹp (chỉ chạy khi có -Clean)
# Default = $true: có trong -Clean mặc định. Mục khác phải gọi tên trong -CleanItems (hoặc 'all').
$CleanCatalog = @(
    @{ Key = 'temp';          Default = $true;  Admin = $false; Name = 'Temp của user (file cũ hơn 1 ngày)' },
    @{ Key = 'npm';           Default = $true;  Admin = $false; Name = 'Cache npm' },
    @{ Key = 'chrome-model';  Default = $true;  Admin = $false; Name = 'Model AI on-device của Chrome' },
    @{ Key = 'firefox-cache'; Default = $true;  Admin = $false; Name = 'Cache Firefox' },
    @{ Key = 'wu';            Default = $true;  Admin = $true;  Name = 'Cache Windows Update' },
    @{ Key = 'devcache';      Default = $false; Admin = $false; Name = 'Cache Selenium/Puppeteer (.cache)' },
    @{ Key = 'hibernate';     Default = $false; Admin = $true;  Name = 'Tắt Hibernate (xoá hiberfil.sys)' }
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
    if ($names -contains 'all') { return $all }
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
        'devcache'      { return @("$HomeDir\.cache\selenium", "$HomeDir\.cache\puppeteer") }
        default         { return @() }
    }
}

# $simulate: chỉ đo, không xoá gì. Luôn trả về đúng 1 object.
function Invoke-CleanItem($item, [bool]$simulate, [bool]$isAdmin) {
    $res = [pscustomobject]@{ Key = $item.Key; Name = $item.Name; Bytes = 0L; Files = 0L; Failed = 0L; Status = '' }
    if ($item.Admin -and -not $isAdmin) {
        $res.Status = 'bỏ qua - cần chạy PowerShell bằng quyền Administrator'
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
    $cleaner = $CleanerType::new($simulate, $cutoff)

    # Windows Update giữ file trong Download: dừng dịch vụ trong lúc xoá rồi bật lại đúng cái đã chạy
    $stopped = @()
    if ($item.Key -eq 'wu' -and -not $simulate) {
        $stopped = @(Get-Service -Name wuauserv, bits -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
        if ($stopped.Count -gt 0) { $stopped | Stop-Service -Force -ErrorAction SilentlyContinue }
    }
    try {
        foreach ($t in @(Get-CleanTargets $item.Key)) {
            if (-not $t) { continue }
            # TEMP trỏ nhầm sang thư mục không phải temp thì không đụng vào
            if ($item.Key -eq 'temp' -and [IO.Path]::GetFileName($t.TrimEnd([char[]]'\/')) -notmatch 'te?mp') {
                $res.Status = 'bỏ qua - thư mục TEMP bất thường: ' + $t
                continue
            }
            try { $cleaner.Run($t) } catch { $res.Status = 'lỗi - ' + $_.Exception.Message }
        }
    } finally {
        if ($stopped.Count -gt 0) { $stopped | Start-Service -ErrorAction SilentlyContinue }
    }
    $res.Bytes = $cleaner.Bytes
    $res.Files = $cleaner.Files
    $res.Failed = $cleaner.Failed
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
            $ans = Read-Host 'Xoá các mục trên? Hãy đóng Chrome/Edge/Firefox và dừng job Selenium/Puppeteer trước (y/N)'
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
                        (Join-Path $env:SystemRoot 'Temp'), (Join-Path $env:SystemRoot 'SoftwareDistribution'))
        $roots = @($candidates | Where-Object { $_ -and [IO.Directory]::Exists($_) } | ForEach-Object { Resolve-Root $_ } | Select-Object -Unique)
        # file lớn nằm ở gốc ổ đĩa mà bộ quét thư mục không thấy
        $extraFiles = @('pagefile.sys', 'hiberfil.sys', 'swapfile.sys' | ForEach-Object { "$sysDrive\$_" } | Where-Object { [IO.File]::Exists($_) })
    }
    foreach ($r in $roots) {
        if (-not [IO.Directory]::Exists($r)) { throw "Không thấy thư mục: $r" }
    }
    if ($roots.Count -eq 0) { throw 'Không có vùng quét nào. Dùng -Path để chỉ định thư mục hoặc ổ đĩa.' }

    Write-Host ('Mornintor: quét ' + ($roots -join ', '))
    $started = Get-Date
    $rootArr = [string[]]$roots
    $keepBytes = [long]($KeepMinKb * 1024)
    $scan = $ScanType::new($rootArr, $keepBytes, $Workers)
    $scan.Start()
    try {
        while (-not $scan.Done) {
            Write-Progress -Activity 'Mornintor - đang quét' -Status ('{0:N0} thư mục' -f $scan.DirCount) -CurrentOperation $scan.Current
            Start-Sleep -Milliseconds 300
        }
    } finally {
        $scan.Cancel = $true
        Write-Progress -Activity 'Mornintor - đang quét' -Completed
    }
    if ($scan.Error) { throw ('Quét lỗi: ' + $scan.Error) }

    $dirs = @{}
    foreach ($kv in $scan.Dirs.GetEnumerator()) { $dirs[$kv.Key] = [long][math]::Floor($kv.Value / 1024) }
    $allRoots = @($roots)
    foreach ($f in $extraFiles) {
        try {
            $dirs[$f] = [long][math]::Floor((New-Object System.IO.FileInfo($f)).Length / 1024)
            $allRoots += $f
        } catch { }
    }

    $drive = [IO.Path]::GetPathRoot($roots[0])
    $di = New-Object -TypeName System.IO.DriveInfo -ArgumentList $drive
    $totalKb = [long][math]::Floor($di.TotalSize / 1024)
    $freeKb = [long][math]::Floor($di.AvailableFreeSpace / 1024)

    $new = [pscustomobject]@{
        Date      = $started.ToString('yyyy-MM-dd', $inv)
        Time      = $started.ToString('s', $inv)
        Seconds   = [int][math]::Round(((Get-Date) - $started).TotalSeconds)
        Drive     = $drive
        TotalKb   = $totalKb
        FreeKb    = $freeKb
        UsedKb    = $totalKb - $freeKb
        Roots     = [string[]]$allRoots
        Dirs      = $dirs
        Denied    = [string[]]@($scan.Denied | Sort-Object -Unique)
        ScanDirs  = $scan.DirCount
        ScanFiles = $scan.FileCount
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
    $html = Build-Html $new $old $cleanResult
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
    Write-Host ('Trống {0} / {1} ({2})' -f (Format-Kb $new.FreeKb), (Format-Kb $new.TotalKb), $new.Drive)
    if ($old) {
        Write-Host ('So với {0}: trống {1}, đã dùng {2}' -f $old.Date, (Format-DeltaKb ($new.FreeKb - $old.FreeKb)), (Format-DeltaKb ($new.UsedKb - $old.UsedKb)))
    }
}
Write-Host ('Report HTML: ' + $outFile)
if ($new -and -not $NoSave) { Write-Host ('Snapshot: ' + $dataDir) }
if ($Open) {
    # ưu tiên Chrome, không thấy thì mở bằng trình duyệt mặc định
    $candidates = @()
    foreach ($hive in 'HKLM', 'HKCU') {
        $v = (Get-ItemProperty -Path ($hive + ':\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe') -ErrorAction SilentlyContinue).'(default)'
        if ($v) { $candidates += $v }
    }
    $candidates += "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    $chrome = $candidates | Where-Object { $_ -and [IO.File]::Exists($_) } | Select-Object -First 1
    try {
        if ($chrome) {
            Start-Process -FilePath $chrome -ArgumentList ('"' + $outFile + '"')
        } else {
            Write-Warning 'Không thấy Chrome, mở bằng trình duyệt mặc định.'
            Start-Process -FilePath $outFile
        }
    } catch {
        Write-Warning ('Không mở được trình duyệt: ' + $_.Exception.Message)
    }
}
Write-Output $outFile
