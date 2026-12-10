#!/bin/bash
# Mornintor cho macOS: quét dung lượng ổ đĩa, so với lần quét trước và chỉ ra chính xác thư mục nào tăng hay giảm.
#
# Không cài đặt gì. Chạy từ link raw trên git (xem README.md), vd:
#   bash <(curl -fsSL https://raw.githubusercontent.com/ynguyengravity/setup-github-runner/win-scan/scan.sh)
# hoặc tải về rồi chạy:  bash scan.sh
# Chạy bằng bash (bản 3.2 có sẵn trên macOS là đủ); bộ quét dùng perl có sẵn của macOS. Không cần sudo.
#
# Kết quả là 1 file HTML tự chứa (mặc định ~/Library/Application Support/Mornintor/reports/<ngày>.html, đường dẫn in ra cuối cùng):
# cây thư mục + file lớn có tìm kiếm/lọc/sắp xếp, so sánh với lần quét trước, thống kê theo loại file, gợi ý dọn dẹp, kiểm kê axios.
# Snapshot lưu cạnh đó (đổi bằng --state-dir) để lần sau so sánh. Chỉ đọc kích thước thư mục, không gửi dữ liệu đi đâu
# (trừ khi bạn thêm --upload).

# ---------------------------------------------------------------- kiểm tra môi trường
if [ -z "${BASH_VERSION:-}" ]; then
    echo "Cần chạy bằng bash, ví dụ: bash scan.sh" >&2
    exit 1
fi
if [ "$(uname -s)" != "Darwin" ]; then
    echo "scan.sh chỉ chạy trên macOS (Windows dùng scan.ps1)." >&2
    exit 1
fi

say() { printf '%s\n' "$*"; }
warn() { printf 'CẢNH BÁO: %s\n' "$*" >&2; }
die() { printf 'Lỗi: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'USAGE'
Mornintor cho macOS: quét dung lượng ổ đĩa, so với lần quét trước, xuất 1 file HTML.

Dùng:  bash scan.sh [tuỳ chọn]

MẶC ĐỊNH (không cần tuỳ chọn nào) script làm đủ 4 bước:
  1. DỌN các mục mặc định (cache npm/Firefox/Homebrew, model AI của Chrome, temp cũ) và XOÁ LUÔN, KHÔNG HỎI;
  2. quét ổ đĩa, so với lần trước, ghi report HTML;
  3. UPLOAD report lên công cụ S3 Upload (ai có link đều xem được), hiện mã QR của link ngay trên terminal và tạo thêm trang QR;
  4. MỞ report (và trang QR) bằng Chrome.
Tắt từng bước bằng --no-clean, --no-upload, --no-open; muốn được hỏi y/N trước khi xoá thì dùng --ask.
(--clean, --yes, --upload, --open vẫn dùng được nhưng là mặc định rồi.)

  --path THƯ_MỤC       Thư mục cần quét (dùng nhiều lần được). Mặc định: /Users, /Applications, /Library, /opt, /usr/local,
                       log và temp của hệ thống, và các thư mục tự tạo ở gốc ổ đĩa.
  --vs YYYY-MM-DD      Ngày snapshot cũ để so sánh. Mặc định: snapshot ngay trước hôm nay.
  --state-dir THƯ_MỤC  Nơi lưu snapshot và report. Mặc định: ~/Library/Application Support/Mornintor
  --out FILE           Đường dẫn file HTML xuất ra. Mặc định: <state-dir>/reports/<ngày>.html (kèm bản sao latest.html).
  --open / --no-open   Mở report bằng Chrome sau khi quét xong (không thấy Chrome thì dùng trình duyệt mặc định). Mặc định: mở.
  --no-save            Không lưu snapshot (lần sau sẽ không có gì để so sánh). File HTML vẫn được ghi.

  --clean / --no-clean Dọn các thứ xoá được trước khi quét (xem --clean-items). Mặc định: dọn và xoá luôn không hỏi.
                       Report và snapshot phản ánh trạng thái sau khi dọn; report có thêm mục "Đã dọn". Không cần sudo.
                       --no-clean = chỉ quét, không xoá gì.
  --ask                Liệt kê dung lượng từng mục rồi hỏi xác nhận (y/N) trước khi xoá (cần terminal).
  --clean-items LIST   Mục cần dọn, cách nhau dấu phẩy. Mặc định: temp,npm,chrome-model,firefox-cache,homebrew-cache.
                       Mục khác phải gọi tên (hoặc 'all' = tất cả):
                         devcache      cache Selenium/Puppeteer/Playwright/Cypress/node-gyp (lần chạy sau phải tải lại)
                         build-cache   cache build (Gradle, Maven, NuGet, Cargo, CocoaPods, SwiftPM, Go, pip, Yarn)
                         xcode-cache   DerivedData, DeviceSupport, CoreSimulator/Caches của Xcode
                         browser-cache cache Chrome/Edge/Brave (Cache, Code Cache, GPUCache)
                         user-caches   file trong ~/Library/Caches không sửa từ --older-than-days ngày
                         user-logs     file trong ~/Library/Logs không sửa từ --older-than-days ngày
                         trash         Thùng rác (~/.Trash; Terminal cần Full Disk Access)
                       Chỉ xoá bên trong thư mục của chính bạn (~, $TMPDIR, /tmp), không động tới dữ liệu cá nhân.
  --older-than-days N  Với user-caches, user-logs: chỉ xoá thứ không được sửa trong từng đó ngày trở lên. Mặc định 30.
  --dry-run            Chỉ đo và liệt kê dung lượng sẽ giải phóng, không xoá gì. Kèm --dry-run thì mặc định KHÔNG upload và
                       KHÔNG mở report (thêm --upload / --open nếu vẫn muốn).
  --yes                Không hỏi xác nhận (đã là mặc định).
  --no-scan            Chỉ dọn, bỏ qua bước quét ổ đĩa (nhanh). Report chỉ có mục "Đã dọn".

  --upload / --no-upload
                       Sau khi quét xong, upload report HTML lên công cụ S3 Upload (--upload-url), hiện mã QR của link ngay trên
                       terminal (cần cửa sổ rộng từ 57 cột, cao từ 27 dòng) và tạo thêm trang QR để mở bằng điện thoại.
                       Ai có link đều xem được report (có tên thư mục và file trên máy). Mặc định: upload.
  --upload-url URL     Địa chỉ công cụ S3 Upload (POST <địa chỉ>/api/upload). Mặc định: https://s3-upload-tool.box.gravity.codes

  --show-min-mb N      Chỉ hiển thị thay đổi từ mức này trở lên (MB). Mặc định 50.
  --keep-min-mb N      Chỉ lưu thư mục từ mức này trở lên vào snapshot và report (MB). Mặc định 1.
  --file-min-mb N      Ghi lại từng file từ mức này trở lên (MB) cho tab "File lớn" (tối đa 3000 file lớn nhất). Mặc định 20.
  --workers N          Số tiến trình quét song song. Mặc định: số lõi CPU (4 đến 8).
  -h, --help           Hiện trợ giúp này.

Mọi lần chạy đều kiểm kê axios trong node_modules (bản bị cài mã độc 1.14.1 / 0.30.4, thư mục plain-crypto-js) và tìm dấu vết RAT
của đợt tấn công 31/03/2026 trên macOS. Kết quả nằm ở tab axios của report và file CSV cạnh đó.
USAGE
}

# ---------------------------------------------------------------- tham số
STATE_DIR=""
OUT=""
VS=""
# mặc định: dọn (xoá luôn không hỏi) -> quét -> upload -> mở report. Tắt bằng --no-clean / --no-upload / --no-open, hỏi bằng --ask.
OPEN=1
OPEN_SET=0
NO_SAVE=0
CLEAN=1
CLEAN_ITEMS=""
DRY_RUN=0
YES=1
ASK=0
NO_SCAN=0
UPLOAD=1
UPLOAD_SET=0
UPLOAD_URL="https://s3-upload-tool.box.gravity.codes"
SHOW_MIN_MB=50
KEEP_MIN_MB=1
FILE_MIN_MB=20
WORKERS=""
OLDER_THAN_DAYS=30
SCAN_PATHS=()

# --tuỳ-chọn=giá-trị -> --tuỳ-chọn giá-trị
ARGS=()
for a in "$@"; do
    case "$a" in
        --*=*) ARGS[${#ARGS[@]}]="${a%%=*}"; ARGS[${#ARGS[@]}]="${a#*=}" ;;
        *) ARGS[${#ARGS[@]}]="$a" ;;
    esac
done
set -- "${ARGS[@]}"

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --open) OPEN=1; OPEN_SET=1; shift ;;
        --no-open) OPEN=0; OPEN_SET=1; shift ;;
        --no-save) NO_SAVE=1; shift ;;
        --clean) CLEAN=1; shift ;;
        --no-clean) CLEAN=0; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --yes) YES=1; ASK=0; shift ;;
        --ask) YES=0; ASK=1; shift ;;
        --no-scan) NO_SCAN=1; shift ;;
        --upload) UPLOAD=1; UPLOAD_SET=1; shift ;;
        --no-upload) UPLOAD=0; UPLOAD_SET=1; shift ;;
        --path|--vs|--state-dir|--out|--clean-items|--upload-url|--show-min-mb|--keep-min-mb|--file-min-mb|--workers|--older-than-days)
            [ $# -ge 2 ] || die "Thiếu giá trị cho $1"
            case "$1" in
                --path) SCAN_PATHS[${#SCAN_PATHS[@]}]="$2" ;;
                --vs) VS="$2" ;;
                --state-dir) STATE_DIR="$2" ;;
                --out) OUT="$2" ;;
                --clean-items) CLEAN_ITEMS="$2" ;;
                --upload-url) UPLOAD_URL="$2" ;;
                --show-min-mb) SHOW_MIN_MB="$2" ;;
                --keep-min-mb) KEEP_MIN_MB="$2" ;;
                --file-min-mb) FILE_MIN_MB="$2" ;;
                --workers) WORKERS="$2" ;;
                --older-than-days) OLDER_THAN_DAYS="$2" ;;
            esac
            shift 2 ;;
        *) die "Tham số không hợp lệ: $1 (xem --help)" ;;
    esac
done

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
is_num() { case "$1" in ''|*[!0-9.]*|*.*.*|.) return 1 ;; esac; return 0; }
is_num "$SHOW_MIN_MB" || die "--show-min-mb phải là số"
is_num "$KEEP_MIN_MB" || die "--keep-min-mb phải là số"
is_num "$FILE_MIN_MB" || die "--file-min-mb phải là số"
is_uint "$OLDER_THAN_DAYS" && [ "$OLDER_THAN_DAYS" -ge 1 ] && [ "$OLDER_THAN_DAYS" -le 36500 ] || die "--older-than-days phải từ 1 đến 36500"
if [ -n "$WORKERS" ]; then is_uint "$WORKERS" && [ "$WORKERS" -ge 1 ] || die "--workers phải là số nguyên dương"; fi
if [ -n "$VS" ]; then
    case "$VS" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) die "--vs phải có dạng YYYY-MM-DD" ;; esac
fi
if [ "$CLEAN" -eq 0 ] && { [ "$DRY_RUN" -eq 1 ] || [ "$ASK" -eq 1 ] || [ "$NO_SCAN" -eq 1 ] || [ -n "$CLEAN_ITEMS" ]; }; then
    die "--dry-run, --ask, --no-scan và --clean-items chỉ dùng khi có dọn dẹp (bỏ --no-clean)."
fi
# xem trước (--dry-run) thì mặc định không upload, không mở report
if [ "$DRY_RUN" -eq 1 ]; then
    [ "$UPLOAD_SET" -eq 1 ] || UPLOAD=0
    [ "$OPEN_SET" -eq 1 ] || OPEN=0
fi

for p in "${SCAN_PATHS[@]}"; do
    [ -d "$p" ] || die "Không thấy thư mục: $p"
    [ "$(cd -P -- "$p" 2>/dev/null && pwd -P)" != "/" ] || die "Không quét được gốc / một lần (dùng --path cho từng thư mục, vd. /Users)."
done
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || die "Không xác định được thư mục home (\$HOME)."
case "$HOME" in /*) ;; *) die "\$HOME không phải đường dẫn tuyệt đối: $HOME" ;; esac
# bỏ dấu / thừa ở cuối ($HOME=/Users/a/ hoặc //)
while [ "${HOME%/}" != "$HOME" ] && [ -n "${HOME%/}" ]; do HOME=${HOME%/}; done
UID_NUM=$(id -u)
HOME_PHYS=$(cd -P -- "$HOME" 2>/dev/null && pwd -P)
if [ "$CLEAN" -eq 1 ]; then
    [ "$UID_NUM" != "0" ] || die "Không dọn dẹp bằng root. Chạy bằng tài khoản người dùng thường (không dùng sudo), hoặc thêm --no-clean để chỉ quét."
    case "$HOME_PHYS" in /?*/?*) ;; *) die "\$HOME không hợp lệ để dọn dẹp (cần dạng /Users/<tên>): $HOME. Thêm --no-clean để chỉ quét." ;; esac
fi
[ -x /usr/bin/perl ] || die "Không thấy /usr/bin/perl (macOS thường có sẵn)."

abs_path() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *) printf '%s/%s' "$PWD" "$1" ;;
    esac
}
[ -n "$STATE_DIR" ] || STATE_DIR="$HOME/Library/Application Support/Mornintor"
STATE_DIR=$(abs_path "$STATE_DIR")
[ -z "$OUT" ] || OUT=$(abs_path "$OUT")
if [ -z "$WORKERS" ]; then
    WORKERS=$(sysctl -n hw.ncpu 2>/dev/null)
    is_uint "$WORKERS" || WORKERS=4
    [ "$WORKERS" -lt 4 ] && WORKERS=4
    [ "$WORKERS" -gt 8 ] && WORKERS=8
fi

mb_to_kb() { awk -v m="$1" 'BEGIN { printf "%d", m * 1024 }'; }
SHOW_KB=$(mb_to_kb "$SHOW_MIN_MB")
KEEP_KB=$(mb_to_kb "$KEEP_MIN_MB")
FILE_KB=$(mb_to_kb "$FILE_MIN_MB")
[ "$FILE_KB" -ge 1024 ] || FILE_KB=1024

MACHINE=$(scutil --get LocalHostName 2>/dev/null)
[ -n "$MACHINE" ] || MACHINE=$(hostname -s 2>/dev/null)
[ -n "$MACHINE" ] || MACHINE="mac"
safe_name() { local r; r=$(printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_'); [ -n "$r" ] || r="unknown"; printf '%s' "$r"; }
SAFE_MACHINE=$(safe_name "$MACHINE")

# ---------------------------------------------------------------- thư mục tạm + file nhúng
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mornintor.XXXXXX") || die "Không tạo được thư mục tạm."
WORK=${WORK%/}
cleanup_work() {
    case "${WORK:-}" in
        */mornintor.??????) [ -d "$WORK" ] && rm -rf "$WORK" ;;
    esac
}
trap cleanup_work EXIT
trap 'exit 130' INT TERM

write_embedded() {
cat >"$WORK/scan.pl" <<'MORNINTOR_PERL_EOF'
#!/usr/bin/perl
# Bộ quét và dựng report cho scan.sh (macOS). Chỉ dùng module lõi của perl có sẵn trên macOS.
# Chế độ: scan (quét + so sánh + report), clean-only (report chỉ có kết quả dọn), qr (trang QR), qrtext (mã QR in ra terminal).
# Mọi chuỗi trong file này là chuỗi byte UTF-8 (không dùng "use utf8"), nên đường dẫn của macOS đi qua nguyên vẹn.
use strict;
use warnings;
no warnings 'recursion';
use POSIX ();
use Fcntl qw(:flock O_WRONLY O_CREAT O_EXCL);
use Errno qw(EEXIST);
use Time::HiRes ();
use Encode ();
use Getopt::Long qw(GetOptions);
use Cwd ();

$| = 1;
my $mode = shift(@ARGV) // '';

my %o = (workers => 8, keep_kb => 1024, file_kb => 20480, show_kb => 51200, no_save => 0, total_kb => 0, free_kb => 0, drive => '/');
my @roots_arg;
GetOptions(
    'root=s'        => \@roots_arg,
    'work=s'        => \$o{work},
    'state-dir=s'   => \$o{state},
    'vs=s'          => \$o{vs},
    'out=s'         => \$o{out},
    'no-save'       => \$o{no_save},
    'workers=i'     => \$o{workers},
    'keep-kb=i'     => \$o{keep_kb},
    'file-kb=i'     => \$o{file_kb},
    'show-kb=i'     => \$o{show_kb},
    'app=s'         => \$o{app},
    'hints=s'       => \$o{hints},
    'machine=s'     => \$o{machine},
    'total-kb=i'    => \$o{total_kb},
    'free-kb=i'     => \$o{free_kb},
    'drive=s'       => \$o{drive},
    'ioc-file=s'    => \$o{ioc_file},
    'clean-tsv=s'   => \$o{clean_tsv},
    'clean-meta=s'  => \$o{clean_meta},
    'template=s'    => \$o{template},
    'url=s'         => \$o{url},
    'title=s'       => \$o{title},
    'when=s'        => \$o{when},
    'cols=i'        => \$o{cols},
    'rows=i'        => \$o{rows},
) or die "Tham số không hợp lệ\n";

# axios bị cài mã độc ngày 2026-03-31 (đã bị npm gỡ): 1.14.1 và 0.30.4, kéo theo plain-crypto-js@4.2.1 (RAT).
my @AXIOS_BAD = ('1.14.1', '0.30.4');
# bản mới nhất mỗi nhánh tại 2026-12-02 (đích khi nâng); cập nhật khi có bản mới
my %AXIOS_LATEST = ('1' => '1.22.0', '0' => '0.36.0');
# bản thấp nhất đã vá các advisory công bố đến 2026-11-28; thấp hơn mức này thì tính là "cần nâng"
my %AXIOS_MINSAFE = ('1' => '1.21.0', '0' => '0.35.0');

my $SPLIT = 3;            # tách việc cho các tiến trình tới độ sâu này, sâu hơn thì quét tuần tự
my $MAX_FILES = 3000;     # số file lớn tối đa ghi vào snapshot và report
my $MAX_EXTS = 3000;      # số đuôi file khác nhau tối đa mỗi tiến trình
my $MAX_BIG = 200000;     # số file lớn tối đa mỗi tiến trình
my $RETENTION_DAYS = 90;
my $WARN_FREE_GB = 30;
my $WARN_DROP_GB = 5;

# ---------------------------------------------------------------- tiện ích
sub fmt_kb {
    my $kb = abs($_[0]);
    my $v = $kb / 1024;
    return sprintf('%.0f MB', $v) if $v < 1024;
    $v /= 1024;
    return sprintf('%.1f GB', $v) if $v < 1024;
    return sprintf('%.1f TB', $v / 1024);
}

sub fmt_delta {
    my $kb = $_[0];
    return '0' if $kb == 0;
    return ($kb > 0 ? '+' : '-') . fmt_kb($kb);
}

sub hesc {
    my $s = $_[0];
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g;
    $s =~ s/'/&#39;/g;
    return $s;
}

# chuỗi JSON: thoát \ " ký tự điều khiển, và < > & để chuỗi nhúng trong <script> không bị cắt ngang.
# Byte không phải UTF-8 hợp lệ (tên file lạ) bị thay bằng U+FFFD.
sub jstr {
    my $s = defined $_[0] ? $_[0] : '';
    my $t = $s;
    unless (utf8::decode($t)) { $t = Encode::decode('UTF-8', $s); }
    $t =~ s/([\\"])/\\$1/g;
    $t =~ s/([\x00-\x1f<>&\x{2028}\x{2029}])/sprintf('\\u%04x', ord($1))/ge;
    utf8::encode($t);
    return '"' . $t . '"';
}

sub slurp {
    my ($f) = @_;
    open(my $fh, '<:raw', $f) or die "Không đọc được $f: $!\n";
    local $/;
    my $d = <$fh>;
    close($fh);
    return $d;
}

sub spit {
    my ($f, $data) = @_;
    open(my $fh, '>:raw', $f) or die "Không ghi được $f: $!\n";
    print $fh $data;
    close($fh) or die "Không ghi được $f: $!\n";
}

sub mkdirs {
    my ($d) = @_;
    return if -d $d;
    my $parent = $d;
    $parent =~ s{/[^/]*\z}{};
    mkdirs($parent) if length($parent) && $parent ne $d;
    mkdir($d) or die "Không tạo được thư mục $d: $!\n" unless -d $d;
}

sub under_root {
    my ($p, $roots) = @_;
    for my $r (@$roots) {
        return 1 if $p eq $r;
        return 1 if index($p, $r . '/') == 0;
    }
    return 0;
}

sub fill_template {
    my ($tpl, $title, $json) = @_;
    my $i = index($tpl, '__DATA__');
    die "Template không có chỗ __DATA__\n" if $i < 0;
    substr($tpl, $i, 8) = $json;
    my $t = hesc($title);
    my $j = index($tpl, '__TITLE__');
    die "Template không có chỗ __TITLE__\n" if $j < 0;
    substr($tpl, $j, 9) = $t;
    return $tpl;
}

# ---------------------------------------------------------------- mã QR in ra terminal
# Port của bộ mã hoá QR trong trang QR (qr.html): chế độ byte, ECC mức M, tự chọn phiên bản 1-40 và mặt nạ (ISO/IEC 18004).
# Hai bảng dưới là dữ liệu chuẩn của tiêu chuẩn, chép từ Project Nayuki QR Code generator (MIT License).
my @QR_ECC_PER_BLOCK = (-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28);
my @QR_NUM_BLOCKS = (-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49);

sub qr_raw_modules {
    my ($ver) = @_;
    my $r = (16 * $ver + 128) * $ver + 64;
    if ($ver >= 2) {
        my $na = int($ver / 7) + 2;
        $r -= (25 * $na - 10) * $na - 55;
        $r -= 36 if $ver >= 7;
    }
    return $r;
}

sub qr_data_codewords {
    my ($ver) = @_;
    return int(qr_raw_modules($ver) / 8) - $QR_ECC_PER_BLOCK[$ver] * $QR_NUM_BLOCKS[$ver];
}

sub qr_gf_mul {
    my ($x, $y) = @_;
    my $z = 0;
    for (my $i = 7; $i >= 0; $i--) {
        $z = ($z << 1) ^ (($z >> 7) * 0x11D);
        $z ^= (($y >> $i) & 1) * $x;
    }
    return $z;
}

sub qr_rs_divisor {
    my ($degree) = @_;
    my @res = ((0) x ($degree - 1), 1);
    my $root = 1;
    for (1 .. $degree) {
        for my $j (0 .. $#res) {
            $res[$j] = qr_gf_mul($res[$j], $root);
            $res[$j] ^= $res[$j + 1] if $j < $#res;
        }
        $root = qr_gf_mul($root, 2);
    }
    return \@res;
}

sub qr_rs_remainder {
    my ($data, $divisor) = @_;
    my @res = (0) x scalar(@$divisor);
    for my $b (@$data) {
        my $factor = $b ^ shift(@res);
        push @res, 0;
        $res[$_] ^= qr_gf_mul($divisor->[$_], $factor) for 0 .. $#$divisor;
    }
    return \@res;
}

sub qr_interleave {
    my ($data, $ver) = @_;
    my $nb = $QR_NUM_BLOCKS[$ver];
    my $ecc_len = $QR_ECC_PER_BLOCK[$ver];
    my $raw = int(qr_raw_modules($ver) / 8);
    my $num_short = $nb - $raw % $nb;
    my $short_len = int($raw / $nb);
    my $div = qr_rs_divisor($ecc_len);
    my @blocks;
    my $k = 0;
    for my $i (0 .. $nb - 1) {
        my $len = $short_len - $ecc_len + ($i < $num_short ? 0 : 1);
        my @dat = @{$data}[$k .. $k + $len - 1];
        $k += $len;
        my $ecc = qr_rs_remainder(\@dat, $div);
        push @dat, 0 if $i < $num_short;
        push @blocks, [@dat, @$ecc];
    }
    my @out;
    for my $x (0 .. $#{$blocks[0]}) {
        for my $j (0 .. $#blocks) {
            push @out, $blocks[$j][$x] if $x != $short_len - $ecc_len || $j >= $num_short;
        }
    }
    return \@out;
}

sub qr_align_positions {
    my ($ver, $size) = @_;
    return () if $ver == 1;
    my $n = int($ver / 7) + 2;
    my $d = $n * 2 - 2;
    my $step = $ver == 32 ? 26 : int(($ver * 4 + 4 + $d - 1) / $d) * 2;
    my @res = (6);
    for (my $pos = $size - 7; @res < $n; $pos -= $step) { splice(@res, 1, 0, $pos); }
    return @res;
}

sub qr_penalty {
    my ($mod, $size) = @_;
    my $add_history = sub {
        my ($run, $h) = @_;
        $run += $size if $h->[0] == 0;
        pop @$h;
        unshift @$h, $run;
    };
    my $count = sub {
        my ($h) = @_;
        my $n = $h->[1];
        my $core = $n > 0 && $h->[2] == $n && $h->[3] == $n * 3 && $h->[4] == $n && $h->[5] == $n;
        return (($core && $h->[0] >= $n * 4 && $h->[6] >= $n) ? 1 : 0) + (($core && $h->[6] >= $n * 4 && $h->[0] >= $n) ? 1 : 0);
    };
    my $terminate = sub {
        my ($color, $run, $h) = @_;
        if ($color) { $add_history->($run, $h); $run = 0; }
        $run += $size;
        $add_history->($run, $h);
        return $count->($h);
    };
    my $res = 0;
    for my $by_col (0, 1) {
        for my $i (0 .. $size - 1) {
            my ($rc, $run, @h) = (0, 0, (0) x 7);
            for my $j (0 .. $size - 1) {
                my $v = $by_col ? $mod->[$j][$i] : $mod->[$i][$j];
                if ($v == $rc) {
                    $run++;
                    if ($run == 5) { $res += 3; } elsif ($run > 5) { $res++; }
                } else {
                    $add_history->($run, \@h);
                    $res += $count->(\@h) * 40 if !$rc;
                    $rc = $v;
                    $run = 1;
                }
            }
            $res += $terminate->($rc, $run, \@h) * 40;
        }
    }
    for my $y (0 .. $size - 2) {
        for my $x (0 .. $size - 2) {
            my $c = $mod->[$y][$x];
            $res += 3 if $c == $mod->[$y][$x + 1] && $c == $mod->[$y + 1][$x] && $c == $mod->[$y + 1][$x + 1];
        }
    }
    my $dark = 0;
    $dark += $_ for map { @$_ } @$mod;
    my $total = $size * $size;
    $res += (int((abs($dark * 20 - $total * 10) + $total - 1) / $total) - 1) * 10;
    return $res;
}

# trả về (kích thước, ma trận [hàng][cột] gồm 0/1)
sub qr_encode {
    my ($text) = @_;
    my @bytes = unpack('C*', $text);
    my ($ver, $cap);
    for ($ver = 1; $ver <= 40; $ver++) {
        $cap = qr_data_codewords($ver) * 8;
        last if 4 + ($ver <= 9 ? 8 : 16) + scalar(@bytes) * 8 <= $cap;
    }
    die "Dữ liệu quá dài cho mã QR\n" if $ver > 40;

    my @bits;
    my $put = sub {
        my ($val, $len) = @_;
        push @bits, ($val >> $_) & 1 for reverse 0 .. $len - 1;
    };
    $put->(4, 4);
    $put->(scalar(@bytes), $ver <= 9 ? 8 : 16);
    $put->($_, 8) for @bytes;
    my $room = $cap - scalar(@bits);
    $put->(0, $room < 4 ? $room : 4);
    $put->(0, (8 - scalar(@bits) % 8) % 8);
    for (my $pad = 0xEC; @bits < $cap; $pad ^= 0xEC ^ 0x11) { $put->($pad, 8); }
    my @data;
    for (my $i = 0; $i < @bits; $i += 8) {
        my $v = 0;
        $v = ($v << 1) | $bits[$i + $_] for 0 .. 7;
        push @data, $v;
    }
    my $cw = qr_interleave(\@data, $ver);

    my $size = $ver * 4 + 17;
    my (@mod, @fn);
    for (1 .. $size) { push @mod, [(0) x $size]; push @fn, [(0) x $size]; }
    my $set_fn = sub {
        my ($x, $y, $dark) = @_;
        $mod[$y][$x] = $dark ? 1 : 0;
        $fn[$y][$x] = 1;
    };

    for my $t (0 .. $size - 1) { $set_fn->(6, $t, $t % 2 == 0); $set_fn->($t, 6, $t % 2 == 0); }
    my $finder = sub {
        my ($cx, $cy) = @_;
        for my $dy (-4 .. 4) {
            for my $dx (-4 .. 4) {
                my $d = abs($dx) > abs($dy) ? abs($dx) : abs($dy);
                my ($xx, $yy) = ($cx + $dx, $cy + $dy);
                $set_fn->($xx, $yy, $d != 2 && $d != 4) if $xx >= 0 && $xx < $size && $yy >= 0 && $yy < $size;
            }
        }
    };
    $finder->(3, 3); $finder->($size - 4, 3); $finder->(3, $size - 4);
    my @ap = qr_align_positions($ver, $size);
    my $na = scalar(@ap);
    for my $ia (0 .. $na - 1) {
        for my $ib (0 .. $na - 1) {
            next if ($ia == 0 && $ib == 0) || ($ia == 0 && $ib == $na - 1) || ($ia == $na - 1 && $ib == 0);
            for my $dy (-2 .. 2) {
                for my $dx (-2 .. 2) {
                    my $d = abs($dx) > abs($dy) ? abs($dx) : abs($dy);
                    $set_fn->($ap[$ia] + $dx, $ap[$ib] + $dy, $d != 1);
                }
            }
        }
    }
    my $format_bits = sub {
        my ($mask) = @_;
        my $rem = $mask;                    # mức M có mã 0, nên dữ liệu định dạng chỉ gồm số mặt nạ
        $rem = ($rem << 1) ^ (($rem >> 9) * 0x537) for 1 .. 10;
        my $bs = (($mask << 10) | $rem) ^ 0x5412;
        my $bit = sub { ($bs >> $_[0]) & 1 };
        $set_fn->(8, $_, $bit->($_)) for 0 .. 5;
        $set_fn->(8, 7, $bit->(6)); $set_fn->(8, 8, $bit->(7)); $set_fn->(7, 8, $bit->(8));
        $set_fn->(14 - $_, 8, $bit->($_)) for 9 .. 14;
        $set_fn->($size - 1 - $_, 8, $bit->($_)) for 0 .. 7;
        $set_fn->(8, $size - 15 + $_, $bit->($_)) for 8 .. 14;
        $set_fn->(8, $size - 8, 1);
    };
    $format_bits->(0);
    if ($ver >= 7) {
        my $rem = $ver;
        $rem = ($rem << 1) ^ (($rem >> 11) * 0x1F25) for 1 .. 12;
        my $vb = ($ver << 12) | $rem;
        for my $m (0 .. 17) {
            my $col = ($vb >> $m) & 1;
            my ($pa, $pb) = ($size - 11 + $m % 3, int($m / 3));
            $set_fn->($pa, $pb, $col);
            $set_fn->($pb, $pa, $col);
        }
    }

    # đặt codeword theo đường zigzag
    my $bi = 0;
    my $total_bits = scalar(@$cw) * 8;
    for (my $right = $size - 1; $right >= 1; $right -= 2) {
        $right = 5 if $right == 6;
        for my $vert (0 .. $size - 1) {
            for my $jj (0, 1) {
                my $x = $right - $jj;
                my $upward = (($right + 1) & 2) == 0;
                my $y = $upward ? $size - 1 - $vert : $vert;
                if (!$fn[$y][$x] && $bi < $total_bits) {
                    $mod[$y][$x] = ($cw->[$bi >> 3] >> (7 - ($bi & 7))) & 1;
                    $bi++;
                }
            }
        }
    }

    my $apply_mask = sub {
        my ($mask) = @_;
        for my $y (0 .. $size - 1) {
            for my $x (0 .. $size - 1) {
                next if $fn[$y][$x];
                my $inv;
                if    ($mask == 0) { $inv = ($x + $y) % 2 == 0; }
                elsif ($mask == 1) { $inv = $y % 2 == 0; }
                elsif ($mask == 2) { $inv = $x % 3 == 0; }
                elsif ($mask == 3) { $inv = ($x + $y) % 3 == 0; }
                elsif ($mask == 4) { $inv = (int($x / 3) + int($y / 2)) % 2 == 0; }
                elsif ($mask == 5) { $inv = $x * $y % 2 + $x * $y % 3 == 0; }
                elsif ($mask == 6) { $inv = ($x * $y % 2 + $x * $y % 3) % 2 == 0; }
                else               { $inv = (($x + $y) % 2 + $x * $y % 3) % 2 == 0; }
                $mod[$y][$x] ^= 1 if $inv;
            }
        }
    };
    my ($best, $min_pen) = (0, undef);
    for my $mk (0 .. 7) {
        $apply_mask->($mk);
        $format_bits->($mk);
        my $p = qr_penalty(\@mod, $size);
        ($best, $min_pen) = ($mk, $p) if !defined($min_pen) || $p < $min_pen;
        $apply_mask->($mk);
    }
    $apply_mask->($best);
    $format_bits->($best);
    return ($size, \@mod);
}

# Vẽ bằng ký tự nửa khối (mỗi ký tự = 2 ô theo chiều dọc), chữ đen nền trắng cố định để quét được cả khi terminal nền tối.
# Trả về (mảng dòng, số cột, số dòng).
sub qr_render {
    my ($size, $mod, $c256) = @_;
    my ($bx, $by) = (4, 2);         # vùng yên tĩnh: 4 ô hai bên, 2 ô trên và dưới (tiết kiệm số dòng)
    my $cols = $size + 2 * $bx;
    my $rows = int(($size + 2 * $by + 1) / 2);
    my $dark = sub {
        my ($x, $y) = @_;
        return ($x >= 0 && $y >= 0 && $x < $size && $y < $size && $mod->[$y][$x]) ? 1 : 0;
    };
    my ($on, $off) = $c256 ? ("\e[38;5;16;48;5;231m", "\e[0m") : ("\e[30;107m", "\e[0m");
    my @ch = (' ', "\xE2\x96\x84", "\xE2\x96\x80", "\xE2\x96\x88");   # sáng/sáng, chỉ ô dưới tối, chỉ ô trên tối, cả hai tối
    my @lines;
    for my $r (0 .. $rows - 1) {
        my ($ty, $by2) = (2 * $r - $by, 2 * $r + 1 - $by);
        push @lines, $on . join('', map { $ch[$dark->($_ - $bx, $ty) * 2 + $dark->($_ - $bx, $by2)] } 0 .. $cols - 1) . $off . "\n";
    }
    return (\@lines, $cols, $rows);
}

if ($mode eq 'qrtext') {
    die "Thiếu --url\n" unless defined $o{url} && length $o{url};
    my ($size, $mod) = qr_encode($o{url});
    my ($lines, $w, $h) = qr_render($size, $mod, ((($ENV{TERM} // '') =~ /256color/) || defined $ENV{COLORTERM}) ? 1 : 0);
    if ($o{cols} && $o{cols} < $w) {
        print "Terminal quá hẹp để hiện mã QR (cần ít nhất $w cột, đang có $o{cols}). Phóng to cửa sổ rồi chạy lại, hoặc quét từ trang QR.\n";
        exit 0;
    }
    print @$lines;
    print "(Mã QR cao $h dòng, cửa sổ đang có $o{rows} dòng: phóng to cửa sổ nếu mã bị cắt.)\n" if $o{rows} && $o{rows} < $h + 4;
    exit 0;
}

# ---------------------------------------------------------------- trang QR
if ($mode eq 'qr') {
    my $json = '{"url":' . jstr($o{url}) . ',"title":' . jstr($o{title}) . ',"machine":' . jstr($o{machine}) . ',"when":' . jstr($o{when}) . '}';
    spit($o{out}, fill_template(slurp($o{template}), $o{title}, $json));
    exit 0;
}

# ---------------------------------------------------------------- kết quả dọn dẹp (do scan.sh ghi vào file TSV)
sub read_clean {
    return undef unless defined $o{clean_tsv} && -f $o{clean_tsv};
    my %meta = (dry => 0, free_before_kb => 0, free_after_kb => 0, drive => '/');
    if (defined $o{clean_meta} && -f $o{clean_meta}) {
        open(my $mh, '<:raw', $o{clean_meta}) or die;
        while (my $l = <$mh>) {
            chomp $l;
            $meta{$1} = $2 if $l =~ /^(\w+)=(.*)\z/;
        }
        close($mh);
    }
    my @rows;
    open(my $fh, '<:raw', $o{clean_tsv}) or die;
    while (my $l = <$fh>) {
        chomp $l;
        my @f = split /\t/, $l, 4;
        next unless @f == 4;
        push @rows, { name => $f[0], kb => $f[1] + 0, files => $f[2] + 0, status => $f[3] };
    }
    close($fh);
    return { meta => \%meta, rows => \@rows };
}

sub clean_html {
    my ($cr) = @_;
    my $sum = 0;
    $sum += $_->{kb} for @{$cr->{rows}};
    my $m = $cr->{meta};
    my @b;
    if ($m->{dry}) {
        push @b, '<h2>Dọn dẹp - chạy thử (chưa xoá gì)</h2>';
        push @b, '<p>Có thể giải phóng <b>' . hesc(fmt_kb($sum)) . '</b>.</p>';
    } else {
        push @b, '<h2>Đã dọn</h2>';
        push @b, '<p>Giải phóng <b>' . hesc(fmt_kb($sum)) . '</b>. Ổ ' . hesc($m->{drive}) . ' trống ' . hesc(fmt_kb($m->{free_before_kb})) . ' &rarr; ' . hesc(fmt_kb($m->{free_after_kb})) . '.</p>';
    }
    push @b, '<table><thead><tr><th>Mục</th><th>Dung lượng</th><th>File</th><th>Ghi chú</th></tr></thead><tbody>';
    for my $r (@{$cr->{rows}}) {
        my $n = reverse(join(',', unpack('(A3)*', reverse(int($r->{files})))));
        push @b, '<tr><td>' . hesc($r->{name}) . '</td><td>' . hesc(fmt_kb($r->{kb})) . '</td><td>' . $n . '</td><td class="hint">' . hesc($r->{status}) . '</td></tr>';
    }
    push @b, '</tbody></table>';
    return join("\n", @b);
}

if ($mode eq 'clean-only') {
    my $cr = read_clean() or die "Không có kết quả dọn\n";
    my $title = $o{title};
    my $css = <<'CSS';
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#78716c;--card:#fff;--line:#e7e5e4}
@media (prefers-color-scheme:dark){:root{--bg:#171412;--fg:#f5f5f4;--muted:#a8a29e;--card:#201c1a;--line:#3a3532}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,-apple-system,sans-serif}
main{max-width:1000px;margin:0 auto;padding:24px 16px 48px}
h1{font-size:22px;margin:0 0 4px}
h2{font-size:17px;margin:32px 0 8px;padding-bottom:6px;border-bottom:1px solid var(--line)}
.hint{color:var(--muted);font-size:13px;font-style:italic}
table{border-collapse:collapse;width:100%;font-size:14px}
th,td{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}
th{color:var(--muted);font-weight:500}
CSS
    my $html = '<!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>' . hesc($title) . '</title><style>' . $css . '</style></head><body><main><h1>' . hesc($title) . '</h1>' . clean_html($cr) . '</main></body></html>';
    spit($o{out}, $html);
    exit 0;
}

die "Chế độ không hợp lệ: $mode\n" unless $mode eq 'scan';

# ---------------------------------------------------------------- vùng quét
my $work = $o{work} or die "Thiếu --work\n";
my $keep_b = $o{keep_kb} * 1024;
my $bigf_b = $o{file_kb} * 1024;

sub default_roots {
    my @c = ('/Users');
    push @c, $ENV{HOME} if defined $ENV{HOME} && length $ENV{HOME};
    # /System/Library/AssetsV2 nằm trên ổ dữ liệu (runtime Simulator iOS, model Apple Intelligence, tài sản macOS): thường chục GB
    push @c, '/Applications', '/Library', '/System/Library/AssetsV2', '/opt', '/usr/local', '/private/var/log', '/private/var/folders', '/private/tmp', '/private/var/tmp', '/cores';
    # các thư mục ở gốc ổ đĩa ngoài mấy thư mục hệ thống (vd. /actions-runner, /work)
    my %skip = map { $_ => 1 } qw(System Users Volumes Applications Library bin sbin usr dev etc home net private tmp var cores opt Network);
    if (opendir(my $dh, '/')) {
        for my $n (sort readdir($dh)) {
            next if $n =~ /^\./ || $skip{$n};
            my $p = "/$n";
            next if -l $p;
            next unless -d $p;
            push @c, $p;
        }
        closedir($dh);
    }
    return grep { -d $_ } @c;
}

my @roots;
if (@roots_arg) {
    for my $r (@roots_arg) {
        die "Không thấy thư mục: $r\n" unless -d $r;
        push @roots, $r;
    }
} else {
    @roots = default_roots();
}
@roots = map { Cwd::realpath($_) } @roots;
@roots = grep { defined $_ && length $_ > 1 } @roots;
# vùng nằm trong vùng khác (hoặc trùng) thì bỏ, nếu không file bị đếm đôi
{
    my (@kept, %seen);
    for my $r (@roots) {
        next if $seen{$r}++;
        my $nested = 0;
        for my $q (@roots) {
            next if $q eq $r;
            $nested = 1 if index($r, $q . '/') == 0;
        }
        push @kept, $r unless $nested;
    }
    @roots = @kept;
}
die "Không có vùng quét nào. Dùng --path để chỉ định thư mục.\n" unless @roots;

# ---------------------------------------------------------------- bộ quét
my (%ext, %seen_ino, @denied, @pkgs, $dircount, $filecount, $outfh, $bigcount, $progfile, $tick);
$dircount = 0;
$filecount = 0;
$bigcount = 0;
$tick = 0;
my @big;   # chỉ dùng ở tiến trình cha: [đường dẫn, byte, mtime]

sub add_ext {
    my ($name, $bytes) = @_;
    my $e = '';
    my $dot = rindex($name, '.');
    if ($dot >= 0 && length($name) - $dot <= 12) {
        $e = lc(substr($name, $dot));
        $e = '' if $e =~ /[\s\x00-\x1f]/;
    }
    my $v = $ext{$e};
    unless ($v) {
        if (keys(%ext) >= $MAX_EXTS) {
            $e = '~';
            $v = $ext{$e} ||= [0, 0];
        } else {
            $v = $ext{$e} = [0, 0];
        }
    }
    $v->[0] += $bytes;
    $v->[1]++;
}

# "version" đầu tiên có giá trị chuỗi trong package.json
sub read_version {
    my ($file) = @_;
    open(my $fh, '<:raw', $file) or return '';
    local $/;
    my $text = <$fh>;
    close($fh);
    if (defined $text && $text =~ /"version"\s*:\s*"([^"]*)"/) {
        my $v = $1;
        # chỉ nhận chuỗi phiên bản dạng thường: giá trị lạ (xuống dòng, ký tự điều khiển, bắt đầu bằng = + - @) bị bỏ
        return $v =~ /\A[0-9][A-Za-z0-9._+~-]{0,63}\z/ ? $v : '';
    }
    return '';
}

# hard link chỉ tính một lần trên TOÀN BỘ các tiến trình: tiến trình đầu tiên tạo được file đánh dấu thì "sở hữu" inode đó
sub claim_ino {
    my ($dev, $ino) = @_;
    my $key = "$dev:$ino";
    return 0 if $seen_ino{$key}++;
    if (sysopen(my $fh, "$work/ino/$dev.$ino", O_WRONLY | O_CREAT | O_EXCL, 0600)) { close($fh); return 1; }
    return $! == EEXIST ? 0 : 1;   # lỗi khác (vd. đầy ổ): vẫn tính, có thể dư chứ không thiếu
}

sub write_progress {
    return unless defined $progfile;
    if (open(my $pf, '>', $progfile)) { print $pf "$dircount $filecount\n"; close($pf); }
}

# Trả về (byte, số file, mtime mới nhất) của cả cây. Ở chế độ plan ($plan là mảng đơn vị việc) chỉ quét file của chính thư mục
# và trả về nút cây; thư mục con ở độ sâu $SPLIT được đẩy vào $plan để các tiến trình con quét.
sub scan_dir {
    my ($dir, $dev, $depth, $plan) = @_;
    $dircount++;
    write_progress() if ++$tick % 2000 == 0;
    my $dh;
    unless (opendir($dh, $dir)) {
        push @denied, $dir if $! == POSIX::EACCES() || $! == POSIX::EPERM();
        return $plan ? { path => $dir, depth => $depth, b => 0, f => 0, n => 0, kids => [], units => [] } : (0, 0, 0);
    }
    my @names = readdir($dh);
    closedir($dh);
    my ($bytes, $files, $newest) = (0, 0, 0);
    my @subs;
    my $in_nm = $dir =~ m{/node_modules\z}i;
    for my $name (@names) {
        next if $name eq '.' || $name eq '..';
        my $p = $dir . '/' . $name;
        my @s = lstat($p);
        next unless @s;
        if (-l _) {
            next;
        } elsif (-d _) {
            next if $s[0] != $dev;   # không đi qua ổ/volume khác (như du -x)
            push @subs, $p;
            push @pkgs, ['plain-crypto-js', $p, ''] if $in_nm && lc($name) eq 'plain-crypto-js';
        } elsif (-f _) {
            if ($s[3] > 1) {
                next unless claim_ino($s[0], $s[1]);   # hard link chỉ tính một lần (trên mọi tiến trình)
            }
            my $len = $s[12] * 512;   # dung lượng thực chiếm trên ổ (như du), file nén/sparse tính theo phần đã cấp phát
            my $mt = $s[9] > 0 ? $s[9] : 0;
            $files++;
            $bytes += $len;
            $newest = $mt if $mt > $newest;
            add_ext($name, $len);
            if ($s[7] < 1048576 && $name eq 'package.json' && $dir =~ m{/node_modules/axios\z}i) {
                push @pkgs, ['axios', $dir, read_version($p)];
            }
            if ($len >= $bigf_b && $p !~ /\n/ && ++$bigcount <= $MAX_BIG) {
                if ($outfh) { print $outfh "F\t$len\t$mt\t$p\n"; } else { push @big, [$p, $len, $mt]; }
            }
        }
    }
    $filecount += $files;

    if ($plan) {
        my $node = { path => $dir, depth => $depth, b => $bytes, f => $files, n => $newest, kids => [], units => [] };
        for my $sp (@subs) {
            if ($depth + 1 < $SPLIT) {
                push @{$node->{kids}}, scan_dir($sp, $dev, $depth + 1, $plan);
            } else {
                push @{$node->{units}}, scalar(@$plan);
                push @$plan, [$sp, $dev];
            }
        }
        return $node;
    }

    for my $sp (@subs) {
        my ($b, $f, $m) = scan_dir($sp, $dev, $depth + 1, undef);
        $bytes += $b;
        $files += $f;
        $newest = $m if $m > $newest;
    }
    if ($bytes >= $keep_b && $outfh && $dir !~ /\n/) { print $outfh "D\t$bytes\t$files\t$newest\t$dir\n"; }
    return ($bytes, $files, $newest);
}

sub next_unit {
    my ($cf) = @_;
    flock($cf, LOCK_EX);
    sysseek($cf, 0, 0);
    my $buf = '';
    sysread($cf, $buf, 20);
    my $n = ($buf =~ /(\d+)/) ? $1 + 0 : 0;
    sysseek($cf, 0, 0);
    syswrite($cf, sprintf('%-20d', $n + 1));
    flock($cf, LOCK_UN);
    return $n;
}

my @units;

sub run_worker {
    my ($id) = @_;
    $progfile = "$work/prog.$id";
    open($outfh, '>:raw', "$work/part.$id") or POSIX::_exit(2);
    open(my $cf, '+<', "$work/counter") or POSIX::_exit(2);
    my $err = '';
    eval {
        while (1) {
            my $idx = next_unit($cf);
            last if $idx >= @units;
            my ($path, $dev) = @{$units[$idx]};
            my ($b, $f, $m) = scan_dir($path, $dev, $SPLIT, undef);
            print $outfh "U\t$idx\t$b\t$f\t$m\n";
        }
        1;
    } or $err = $@ || 'lỗi không rõ';
    if ($err ne '') { $err =~ s/\s+/ /g; print $outfh "ERR\t$err\n"; }
    for my $e (keys %ext) {
        next if $e =~ /[\t\n]/;
        print $outfh "E\t$e\t$ext{$e}[0]\t$ext{$e}[1]\n";
    }
    for my $pk (@pkgs) { next if $pk->[1] =~ /\n/; print $outfh "P\t$pk->[0]\t$pk->[2]\t$pk->[1]\n"; }
    for my $d (@denied) { next if $d =~ /\n/; print $outfh "X\t$d\n"; }
    print $outfh "C\t$dircount\t$filecount\n";
    print $outfh "Z\n";
    close($outfh);
    write_progress();
    POSIX::_exit($err eq '' ? 0 : 1);
}

mkdir("$work/ino");
my $started = time();
print STDERR 'Mornintor: quét ' . join(', ', @roots) . "\n";

my @plan_nodes;
for my $r (@roots) {
    my @st = lstat($r);
    next unless @st;
    push @plan_nodes, scan_dir($r, $st[0], 0, \@units);
}
my $plan_dirs = $dircount;
my $plan_files = $filecount;

my %unit_stat;
my ($worker_dirs, $worker_files) = (0, 0);
my %ext_all;
my @pkgs_all = @pkgs;
my @denied_all = @denied;
my %dirs;
my $nworkers = $o{workers} < 1 ? 1 : $o{workers};
$nworkers = @units if @units < $nworkers;
my @worker_errors;

if (@units) {
    spit("$work/counter", sprintf('%-20d', 0));
    my %kids;
    my $tty = -t STDERR;
    for my $id (1 .. $nworkers) {
        my $pid = fork();
        die "Không tạo được tiến trình con: $!\n" unless defined $pid;
        if ($pid == 0) {
            # tiến trình con: bỏ dữ liệu của bước plan để không đếm đôi
            %ext = (); %seen_ino = (); @denied = (); @pkgs = (); @big = ();
            $dircount = 0; $filecount = 0; $bigcount = 0; $tick = 0;
            run_worker($id);
            POSIX::_exit(0);
        }
        $kids{$pid} = $id;
    }
    my $last = 0;
    while (%kids) {
        my $pid = waitpid(-1, POSIX::WNOHANG());
        if ($pid > 0) {
            my $id = delete $kids{$pid};
            if ($? != 0) {
                my $sig = $? & 127;
                push @worker_errors, "tiến trình $id " . ($sig ? "bị dừng bởi tín hiệu $sig" : 'thoát với mã ' . ($? >> 8));
            }
            next;
        }
        if ($pid < 0) { last; }
        if ($tty && Time::HiRes::time() - $last >= 0.4) {
            $last = Time::HiRes::time();
            my ($d, $f) = ($plan_dirs, $plan_files);
            for my $id (1 .. $nworkers) {
                if (open(my $pf, '<', "$work/prog.$id")) {
                    my $l = <$pf>;
                    close($pf);
                    if (defined $l && $l =~ /^(\d+) (\d+)/) { $d += $1; $f += $2; }
                }
            }
            printf STDERR "\r  đang quét: %s thư mục, %s file   ", scalar(reverse(join(',', unpack('(A3)*', reverse($d))))), scalar(reverse(join(',', unpack('(A3)*', reverse($f)))));
        }
        Time::HiRes::sleep(0.15);
    }
    print STDERR "\r" . (' ' x 60) . "\r" if $tty;

    for my $id (1 .. $nworkers) {
        my $pf = "$work/part.$id";
        my $fh;
        unless (open($fh, '<:raw', $pf)) { push @worker_errors, "không đọc được kết quả của tiến trình $id"; next; }
        my $complete = 0;
        while (my $l = <$fh>) {
            chomp $l;
            my $t = substr($l, 0, 1);
            if ($t eq 'D') {
                my @f = split /\t/, $l, 5;
                $dirs{$f[4]} = [$f[1], $f[2], $f[3]] if @f == 5;
            } elsif ($t eq 'F') {
                my @f = split /\t/, $l, 4;
                push @big, [$f[3], $f[1], $f[2]] if @f == 4;
            } elsif ($t eq 'U') {
                my @f = split /\t/, $l;
                $unit_stat{$f[1]} = [$f[2], $f[3], $f[4]] if @f == 5;
            } elsif ($t eq 'E' && substr($l, 0, 2) eq "E\t") {
                my @f = split /\t/, $l, 4;
                if (@f == 4) { my $v = $ext_all{$f[1]} ||= [0, 0]; $v->[0] += $f[2]; $v->[1] += $f[3]; }
            } elsif ($t eq 'P') {
                my @f = split /\t/, $l, 4;
                push @pkgs_all, [$f[1], $f[3], $f[2]] if @f == 4;
            } elsif ($t eq 'X') {
                my @f = split /\t/, $l, 2;
                push @denied_all, $f[1] if @f == 2;
            } elsif ($t eq 'C') {
                my @f = split /\t/, $l;
                $worker_dirs += $f[1]; $worker_files += $f[2];
            } elsif (substr($l, 0, 4) eq "ERR\t") {
                push @worker_errors, 'tiến trình ' . $id . ': ' . substr($l, 4);
            } elsif ($l eq 'Z') {
                $complete = 1;
            }
        }
        close($fh);
        push @worker_errors, "tiến trình $id không hoàn tất" unless $complete;
    }
}
# phần ext của tiến trình cha (file nằm ở các thư mục nông)
for my $e (keys %ext) { my $v = $ext_all{$e} ||= [0, 0]; $v->[0] += $ext{$e}[0]; $v->[1] += $ext{$e}[1]; }

# tổng của các thư mục nông = file của chính nó + thư mục con + đơn vị việc
sub finalize {
    my ($n) = @_;
    my ($b, $f, $m) = ($n->{b}, $n->{f}, $n->{n});
    for my $k (@{$n->{kids}}) {
        my @s = finalize($k);
        $b += $s[0]; $f += $s[1]; $m = $s[2] if $s[2] > $m;
    }
    for my $u (@{$n->{units}}) {
        my $s = $unit_stat{$u} or next;
        $b += $s->[0]; $f += $s->[1]; $m = $s->[2] if $s->[2] > $m;
    }
    if (($b >= $keep_b || $n->{depth} == 0) && $n->{path} !~ /\n/) { $dirs{$n->{path}} = [$b, $f, $m]; }
    return ($b, $f, $m);
}
finalize($_) for @plan_nodes;
my $scan_seconds = time() - $started;
$scan_seconds = 0 if $scan_seconds < 0;
$dircount = $plan_dirs + $worker_dirs;
$filecount = $plan_files + $worker_files;

my $incomplete = @worker_errors ? 1 : 0;
my $incomplete_msg = join('; ', @worker_errors);
if ($incomplete) {
    print STDERR "CẢNH BÁO: quét chưa trọn vẹn, kết quả có thể thiếu: $incomplete_msg\n";
    print STDERR "CẢNH BÁO: snapshot lần này không được lưu (để lần sau không so sánh nhầm). Hãy chạy lại.\n" unless $o{no_save};
}

# axios: bỏ trùng
my (@pk, %pkseen);
for my $p (@pkgs_all) {
    my $k = $p->[0] . '|' . $p->[1];
    next if $pkseen{$k}++;
    push @pk, $p;
}
@pk = sort { $a->[1] cmp $b->[1] } @pk;

# ---------------------------------------------------------------- bảng KB
my %dir_kb;   # đường dẫn -> [KB, số file, mtime]
for my $p (keys %dirs) {
    my $v = $dirs{$p};
    $dir_kb{$p} = [POSIX::floor($v->[0] / 1024), $v->[1], $v->[2]];
}
@big = sort { $b->[1] <=> $a->[1] } @big;
my $big_total = scalar(@big);
@big = @big[0 .. $MAX_FILES - 1] if @big > $MAX_FILES;
my %file_kb;
for my $b (@big) { $file_kb{$b->[0]} = [POSIX::floor($b->[1] / 1024), $b->[2]]; }
# quá $MAX_FILES file lớn thì chỉ giữ các file lớn nhất: ngưỡng thực tế cao hơn --file-min, ghi đúng để so sánh không báo nhầm "mới/đã xoá"
my $file_min_eff = $o{file_kb};
if ($big_total > $MAX_FILES && @big) {
    my $min_kept = POSIX::floor($big[-1]->[1] / 1024);
    $file_min_eff = $min_kept + 1 if $min_kept + 1 > $file_min_eff;
}
my @ext_rows;
{
    my @keys = sort { $ext_all{$b}[0] <=> $ext_all{$a}[0] } keys %ext_all;
    @keys = @keys[0 .. 199] if @keys > 200;
    for my $k (@keys) { push @ext_rows, [lc($k), POSIX::floor($ext_all{$k}[0] / 1024), $ext_all{$k}[1]]; }
}

my @t = localtime($started);
my $date = POSIX::strftime('%Y-%m-%d', @t);
my $time_iso = POSIX::strftime('%Y-%m-%dT%H:%M:%S', @t);
my $machine = defined $o{machine} && length $o{machine} ? $o{machine} : 'máy';
my $total_kb = $o{total_kb};
my $free_kb = $o{free_kb};
my $used_kb = $total_kb - $free_kb;
my $drive = $o{drive};

# ---------------------------------------------------------------- snapshot (TSV, cùng định dạng với bản Windows)
# Dòng '#key=value', rồi 'D<tab>KB<tab>số file<tab>mtime<tab>đường dẫn' (thư mục) và 'F<tab>KB<tab>mtime<tab>đường dẫn' (file lớn).
my $state = $o{state} or die "Thiếu --state-dir\n";
my $data_dir = "$state/data";
my $report_dir = "$state/reports";

sub snapshot_dates {
    return () unless -d $data_dir;
    opendir(my $dh, $data_dir) or return ();
    my @d = sort map { /^(\d{4}-\d{2}-\d{2})\.tsv\z/ ? $1 : () } readdir($dh);
    closedir($dh);
    return @d;
}

sub read_snapshot {
    my ($file, $d) = @_;
    my (%dirs_o, %files_o, %meta);
    open(my $fh, '<:raw', $file) or die "Không đọc được snapshot $file: $!\n";
    while (my $l = <$fh>) {
        chomp $l;
        next unless length $l;
        if (substr($l, 0, 1) eq '#') {
            $meta{$1} = $2 if $l =~ /^#([^=]+)=(.*)\z/;
        } elsif ($l =~ /^D\t/) {
            my @f = split /\t/, $l, 5;
            $dirs_o{$f[4]} = [$f[1] + 0, $f[2] + 0, $f[3] + 0] if @f == 5;
        } elsif ($l =~ /^F\t/) {
            my @f = split /\t/, $l, 4;
            $files_o{$f[3]} = [$f[1] + 0, $f[2] + 0] if @f == 4;
        }
    }
    close($fh);
    return {
        date => $d, time => $meta{time} // '', seconds => ($meta{seconds} // 0) + 0, drive => $meta{drive} // '/',
        total_kb => ($meta{total_kb} // 0) + 0, free_kb => ($meta{free_kb} // 0) + 0, used_kb => ($meta{used_kb} // 0) + 0,
        roots => [split /\|/, ($meta{roots} // '')], dirs => \%dirs_o, files => \%files_o,
        keep_kb => exists $meta{keep_min_kb} ? $meta{keep_min_kb} + 0 : 10240,
        file_kb => exists $meta{file_min_kb} ? $meta{file_min_kb} + 0 : 0,
        has_files => exists $meta{file_min_kb} ? 1 : 0,
    };
}

sub save_snapshot {
    my ($file) = @_;
    my $tmp = "$file.tmp$$";
    open(my $fh, '>:raw', $tmp) or die "Không ghi được snapshot $tmp: $!\n";
    print $fh "#mornintor-mac=2\n#time=$time_iso\n#seconds=$scan_seconds\n#drive=$drive\n#total_kb=$total_kb\n#free_kb=$free_kb\n#used_kb=$used_kb\n";
    print $fh '#roots=' . join('|', @roots) . "\n#keep_min_kb=$o{keep_kb}\n#file_min_kb=$file_min_eff\n";
    for my $p (sort keys %dir_kb) {
        next if $p =~ /[\t\n]/;
        my $v = $dir_kb{$p};
        print $fh "D\t$v->[0]\t$v->[1]\t$v->[2]\t$p\n";
    }
    for my $p (sort keys %file_kb) {
        next if $p =~ /[\t\n]/;
        my $v = $file_kb{$p};
        print $fh "F\t$v->[0]\t$v->[1]\t$p\n";
    }
    close($fh) or die "Không ghi được snapshot: $!\n";
    rename($tmp, $file) or die "Không đổi tên snapshot: $!\n";
}

my @dates = snapshot_dates();
my $old;
{
    my $old_date;
    if (defined $o{vs} && length $o{vs}) {
        die "Không có snapshot ngày $o{vs} trong $data_dir (có: " . join(', ', @dates) . ")\n" unless grep { $_ eq $o{vs} } @dates;
        $old_date = $o{vs};
    } else {
        my @before = grep { $_ lt $date } @dates;
        $old_date = $before[-1] if @before;
    }
    $old = read_snapshot("$data_dir/$old_date.tsv", $old_date) if defined $old_date;
}

# ---------------------------------------------------------------- JSON cho report
my $title = 'Báo cáo ổ đĩa - ' . $machine . ' - ' . $date;
$title .= ' (so với ' . $old->{date} . ')' if $old;

my @dir_rows;
for my $p (keys %dir_kb) {
    my $v = $dir_kb{$p};
    my $ok = -1;
    $ok = $old->{dirs}{$p}[0] if $old && exists $old->{dirs}{$p};
    push @dir_rows, '[' . jstr($p) . ",$v->[0],$v->[1],$v->[2],$ok]";
}
my @file_rows;
for my $p (keys %file_kb) {
    my $v = $file_kb{$p};
    my $ok = -1;
    $ok = $old->{files}{$p}[0] if $old && exists $old->{files}{$p};
    push @file_rows, '[' . jstr($p) . ",$v->[0],$v->[1],$ok]";
}
# có ở snapshot cũ mà không còn ở lần này (đã xoá hoặc nhỏ hơn ngưỡng lưu); chỉ xét trong các vùng quét lần này
if ($old) {
    for my $p (keys %{$old->{dirs}}) {
        next if exists $dir_kb{$p};
        next unless under_root($p, \@roots);
        push @dir_rows, '[' . jstr($p) . ',-1,0,0,' . $old->{dirs}{$p}[0] . ']';
    }
    if ($old->{has_files}) {
        for my $p (keys %{$old->{files}}) {
            next if exists $file_kb{$p};
            next unless under_root($p, \@roots);
            push @file_rows, '[' . jstr($p) . ',-1,0,' . $old->{files}{$p}[0] . ']';
        }
    }
}
my @ext_json = map { '[' . jstr($_->[0]) . ",$_->[1],$_->[2]]" } @ext_rows;

# gợi ý dọn: file TSV "mức @@ regex @@ giải thích" (regex kiểu JavaScript, so với đường dẫn đầy đủ, khớp mẫu đầu tiên)
my @hint_rows;
{
    open(my $hf, '<:raw', $o{hints}) or die "Không đọc được $o{hints}: $!\n";
    while (my $l = <$hf>) {
        chomp $l;
        next if $l =~ /^\s*(#|$)/;
        my @f = split / @@ /, $l, 3;
        next unless @f == 3;
        push @hint_rows, '[' . jstr($f[1]) . ',' . jstr($f[2]) . ',' . jstr($f[0]) . ']';
    }
    close($hf);
}

my @ioc;
if (defined $o{ioc_file} && -f $o{ioc_file}) {
    open(my $ih, '<:raw', $o{ioc_file}) or die;
    while (my $l = <$ih>) { chomp $l; push @ioc, $l if length $l; }
    close($ih);
}

my @pk_rows = map { '[' . jstr($_->[0]) . ',' . jstr($_->[1]) . ',' . jstr($_->[2]) . ']' } @pk;
my @j;
push @j, '"v":2', '"os":"mac"', '"incomplete":' . ($incomplete ? 'true' : 'false'), '"incompleteMsg":' . jstr($incomplete_msg), '"title":' . jstr($title), '"machine":' . jstr($machine), '"date":' . jstr($date), '"time":' . jstr($time_iso);
push @j, '"sec":' . $started, '"seconds":' . $scan_seconds, '"drive":' . jstr($drive);
push @j, '"totalKb":' . $total_kb, '"freeKb":' . $free_kb, '"usedKb":' . $used_kb;
push @j, '"scanDirs":' . $dircount, '"scanFiles":' . $filecount;
push @j, '"roots":[' . join(',', map { jstr($_) } @roots) . ']', '"fileRoots":[]';
my %den_seen;
my @den = sort grep { !$den_seen{$_}++ } @denied_all;
push @j, '"denied":[' . join(',', map { jstr($_) } @den) . ']';
push @j, '"opts":{"keepMinKb":' . $o{keep_kb} . ',"fileMinKb":' . $file_min_eff . ',"showMinKb":' . $o{show_kb} . ',"warnFreeKb":' . ($WARN_FREE_GB * 1024 * 1024) . ',"warnDropKb":' . ($WARN_DROP_GB * 1024 * 1024) . '}';
if ($old) {
    push @j, '"old":{"date":' . jstr($old->{date}) . ',"time":' . jstr($old->{time}) . ',"freeKb":' . $old->{free_kb} . ',"usedKb":' . $old->{used_kb} . ',"keepMinKb":' . $old->{keep_kb} . ',"fileMinKb":' . $old->{file_kb} . ',"hasFiles":' . ($old->{has_files} ? 'true' : 'false') . ',"roots":[' . join(',', map { jstr($_) } @{$old->{roots}}) . ']}';
} else {
    push @j, '"old":null';
}
push @j, '"dirs":[' . join(',', @dir_rows) . ']';
push @j, '"files":[' . join(',', @file_rows) . ']';
push @j, '"axios":{"items":[' . join(',', @pk_rows) . '],"ioc":[' . join(',', map { jstr($_) } @ioc) . '],"drives":[],"bad":[' . join(',', map { jstr($_) } @AXIOS_BAD) . '],"latest":{"1":' . jstr($AXIOS_LATEST{1}) . ',"0":' . jstr($AXIOS_LATEST{0}) . '},"minSafe":{"1":' . jstr($AXIOS_MINSAFE{1}) . ',"0":' . jstr($AXIOS_MINSAFE{0}) . '}}';
push @j, '"ext":[' . join(',', @ext_json) . ']';
push @j, '"hints":[' . join(',', @hint_rows) . ']';
my $cr = read_clean();
push @j, '"cleanHtml":' . ($cr ? jstr(clean_html($cr)) : 'null');
my $json = '{' . join(',', @j) . '}';

my $html = fill_template(slurp($o{app}), $title, $json);

# ---------------------------------------------------------------- ghi file
my ($out_file, $is_default_out);
if (defined $o{out} && length $o{out}) {
    $out_file = $o{out};
} else {
    $out_file = "$report_dir/$date.html";
    $is_default_out = 1;
}
{
    my $d = $out_file;
    $d =~ s{/[^/]*\z}{};
    mkdirs(length $d ? $d : '.');
}
spit($out_file, $html);
spit("$report_dir/latest.html", $html) if $is_default_out;

if (!$o{no_save} && !$incomplete) {
    mkdirs($data_dir);
    save_snapshot("$data_dir/$date.tsv");
    my $cutoff = POSIX::strftime('%Y-%m-%d', localtime(time() - $RETENTION_DAYS * 86400));
    for my $d (@dates) { unlink("$data_dir/$d.tsv") if $d lt $cutoff; }
}

# ---------------------------------------------------------------- tóm tắt trên console + CSV axios
sub grp {
    my ($n) = @_;
    return scalar(reverse(join(',', unpack('(A3)*', reverse(int($n))))));
}

sub axios_state {
    my ($kind, $ver) = @_;
    return 'BỊ CÀI MÃ ĐỘC (package độc plain-crypto-js)' if $kind eq 'plain-crypto-js';
    return 'BỊ CÀI MÃ ĐỘC' if grep { $_ eq $ver } @AXIOS_BAD;
    if ($ver =~ /^(\d+)\.(\d+)\.(\d+)/) {
        my @v = ($1 + 0, $2 + 0, $3 + 0);
        my @m = split /\./, $AXIOS_MINSAFE{$v[0] == 0 ? '0' : '1'};
        for my $i (0 .. 2) {
            return 'cần nâng' if $v[$i] < $m[$i];
            return 'đã vá' if $v[$i] > $m[$i];
        }
        return 'đã vá';
    }
    return 'không rõ';
}

print "Quét " . grp($dircount) . " thư mục, " . grp($filecount) . " file trong $scan_seconds giây\n";
my ($ax_n, $ax_bad, $ax_old) = (0, 0, 0);
my @csv = ('Máy,Phiên bản axios,Trạng thái,Đường dẫn tới axios');
for my $p (@pk) {
    my $st = axios_state($p->[0], $p->[2]);
    if ($p->[0] eq 'plain-crypto-js') { $ax_bad++; }
    else {
        $ax_n++;
        if ($st eq 'BỊ CÀI MÃ ĐỘC') { $ax_bad++; } elsif ($st eq 'cần nâng') { $ax_old++; }
    }
    my $q = sub { my $s = shift; $s =~ s/"/""/g; return '"' . $s . '"'; };
    push @csv, join(',', $q->($machine), $q->($p->[2]), $q->($st), $q->($p->[1]));
}
print "axios (máy $machine): $ax_n bản, cần nâng $ax_old, bị cài mã độc $ax_bad, dấu vết RAT " . scalar(@ioc) . "\n";
if (@csv > 1) {
    my $safe = $machine;
    $safe =~ s/[^A-Za-z0-9._-]/_/g;
    my $csv_file = "$report_dir/axios-$safe-$date.csv";
    eval {
        mkdirs($report_dir);
        spit($csv_file, "\xEF\xBB\xBF" . join("\r\n", @csv) . "\r\n");
        print "axios CSV (máy, phiên bản, đường dẫn): $csv_file\n";
        1;
    } or print STDERR 'CẢNH BÁO: không ghi được file CSV axios: ' . ($@ // '') . "\n";
}
print STDERR "CẢNH BÁO: CÓ DẤU HIỆU axios bị cài mã độc: xem tab axios trong report và xử lý như máy đã bị xâm nhập.\n" if $ax_bad > 0 || @ioc;
print 'Trống ' . fmt_kb($free_kb) . ' / ' . fmt_kb($total_kb) . " ($drive)\n";
if ($old) {
    print 'So với ' . $old->{date} . ': trống ' . fmt_delta($free_kb - $old->{free_kb}) . ', đã dùng ' . fmt_delta($used_kb - $old->{used_kb}) . "\n";
}
if (@den) {
    print grp(scalar(@den)) . " thư mục không đọc được (cấp Full Disk Access cho Terminal trong System Settings > Privacy & Security rồi chạy lại để đọc thêm)\n";
}
print "Report HTML: $out_file\n";
print "Snapshot: $data_dir\n" unless $o{no_save} || $incomplete;
spit("$work/report_path", $out_file);
exit 0;
MORNINTOR_PERL_EOF
cat >"$WORK/app.html" <<'MORNINTOR_APP_EOF'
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
body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.45 system-ui,-apple-system,"Helvetica Neue",sans-serif}
code{background:var(--code);padding:1px 5px;border-radius:4px;font:12.5px ui-monospace,Menlo,monospace;word-break:break-all}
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
    <div class="search"><input id="q" type="search" placeholder="Tìm: node_modules, &gt;500mb, +100mb, old:90d, ext:dmg ...  (phím /)" autocomplete="off" spellcheck="false"><button id="qh" title="Cú pháp tìm kiếm">?</button></div>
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
      <tr><td><code>ext:dmg</code></td><td>file có đuôi .dmg</td></tr>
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
function win(p) { return p; }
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
function psq(p) { return "'" + p.replace(/'/g, "'\\''") + "'"; }
// đường dẫn tuyệt đối trong dấu nháy đơn (nháy đơn thoát bằng '\''); tên có xuống dòng thì không trích dẫn an toàn được
function rmCmd(n) {
  if (/[\r\n\u0000]/.test(n.p) || n.p.charAt(0) !== '/') return null;
  return 'rm ' + (n.isFile ? '-f' : '-rf') + ' -- ' + psq(n.p);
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
      label += '/' + only.name;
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
  s += '<div class="card"><div class="k">Không thấy trong vùng quét</div><div class="v">' + esc(fmtKb(Math.max(0, D.usedKb - D.scannedKb))) + '</div><div class="s">macOS (System), swap/VM, snapshot Time Machine, thư mục không đọc được</div></div>';
  s += '</div>';
  if (D.freeKb < D.opts.warnFreeKb) s += '<div class="warn">Ổ đĩa chỉ còn ' + esc(fmtKb(D.freeKb)) + ' trống.</div>';
  if (old && (old.freeKb - D.freeKb) > D.opts.warnDropKb) s += '<div class="warn">Mất ' + esc(fmtKb(old.freeKb - D.freeKb)) + ' dung lượng trống kể từ ' + esc(old.date) + '.</div>';
  if (D.incomplete) s += '<div class="alert"><b>Lần quét này CHƯA TRỌN VẸN</b> (' + esc(D.incompleteMsg || '') + '). Dung lượng và kiểm kê axios có thể thiếu; snapshot không được lưu. Hãy chạy lại.</div>';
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

  s += '<h2>Quét</h2><p class="mut">Quét lúc ' + esc(D.time.replace('T', ' ')) + ' trong ' + D.seconds + ' giây: ' + fmtN(D.scanDirs) + ' thư mục, ' + fmtN(D.scanFiles) + ' file. Lưu thư mục từ ' + esc(fmtKb(keepKb)) + ', file từ ' + esc(fmtKb(fileKb)) + ' (' + fmtN(D.files.length) + ' file). Kích thước là dung lượng thực chiếm trên ổ (như du): file nén/sparse tính theo phần đã cấp phát, hard link tính một lần.</p>';
  s += '<p>Vùng quét: ' + D.roots.map(function (r) { return '<code>' + esc(win(r)) + '</code>'; }).join(' ') + '</p>';
  if (D.denied.length) {
    s += '<details class="note"><summary><b>' + fmtN(D.denied.length) + ' thư mục không đọc được</b> (thư mục hệ thống, của người dùng khác, hoặc bị macOS chặn: cấp Full Disk Access cho Terminal trong System Settings &gt; Privacy &amp; Security rồi chạy lại để đọc thêm)</summary><ul>' +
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
  s += '<div class="card"><div class="k">Không thấy trong vùng quét</div><div class="v">' + dHtml(other) + '</div><div class="s">macOS (System), swap/VM, snapshot Time Machine, thư mục không đọc được, ổ khác</div></div>';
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
    var s = '<div class="alert"><b>CÓ DẤU HIỆU axios bị cài mã độc.</b> Xử lý như máy đã bị xâm nhập: cô lập máy khỏi mạng, xoá <code>node_modules/plain-crypto-js</code>, gỡ <code>/Library/Caches/com.apple.act.mond</code> (cần sudo) và các file <code>.*.scpt</code> lạ trong <code>/tmp</code>, kiểm tra tiến trình lạ gọi <code>osascript</code>, đổi toàn bộ token/mật khẩu/SSH key từng dùng trên máy, rồi cài lại axios sạch (' + esc(axLatestText()) + ').<ul>';
    axRows.filter(function (r) { return r.st === 'bad'; }).slice(0, 20).forEach(function (r) {
      s += '<li>' + esc(win(r.path)) + (r.ver ? ' (axios ' + esc(r.ver) + ')' : ' (package độc plain-crypto-js)') + '</li>';
    });
    AX.ioc.forEach(function (i) { s += '<li>' + esc(i) + '</li>'; });
    return s + '</ul></div>';
  }
  var note = (D.incomplete ? ' <b>Lần quét này chưa trọn vẹn nên kết quả có thể thiếu.</b>' : '') + (D.denied && D.denied.length ? ' Có ' + fmtN(D.denied.length) + ' thư mục không đọc được (chưa được kiểm tra).' : '');
  return '<div class="' + (D.incomplete ? 'alert' : 'okbox') + '">Không thấy axios bản bị cài mã độc (' + AX.bad.map(esc).join(', ') + '), không thấy thư mục <code>plain-crypto-js</code> và không thấy dấu vết RAT trên máy này. Đây là kiểm tra tại thời điểm quét: mã độc tự xoá một phần dấu vết nên kết quả không chứng minh máy chưa từng cài. Hai bản độc chỉ tồn tại khoảng 3 giờ ngày 31/03/2026.' + note + '</div>';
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
      if (c) copy(c, t); else window.alert('Đường dẫn có dấu nháy đặc biệt, hãy xoá bằng Finder.');
    } else if (t.hasAttribute('data-grp')) {
      var items = (grpItems[t.getAttribute('data-grp')] || []).slice(0, 200);
      var lines = items.map(rmCmd).filter(Boolean);
      copy(lines.join('\n'), t);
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
MORNINTOR_APP_EOF
cat >"$WORK/qr.html" <<'MORNINTOR_QR_EOF'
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
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,-apple-system,"Helvetica Neue",sans-serif;padding:16px}
main{width:100%;max-width:440px;background:var(--card);border:1px solid var(--line);border-radius:12px;padding:24px;text-align:center}
h1{font-size:18px;margin:0 0 2px}
.sub{color:var(--muted);font-size:13px;margin:0 0 16px}
#qr{width:min(100%,340px);margin:0 auto;border-radius:8px;overflow:hidden;border:1px solid var(--line)}
#qr svg{display:block;width:100%;height:auto}
.hint{margin:14px 0 6px}
.url{word-break:break-all;font:12.5px ui-monospace,Menlo,monospace;margin:6px 0 12px}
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
MORNINTOR_QR_EOF
cat >"$WORK/hints.txt" <<'MORNINTOR_HINTS_EOF'
# mức @@ regex (JavaScript, không phân biệt hoa thường, so với đường dẫn đầy đủ) @@ giải thích / gợi ý
# Mức: s = xoá được (tự tạo lại), r = cân nhắc (cần người quyết định), k = hệ thống, không nên xoá tay.
# Khớp mẫu đầu tiên, nên mẫu cụ thể đặt trước mẫu chung.
s @@ /\.Trash(/|$) @@ Thùng rác - Finder > Empty Trash
r @@ /Install macOS [^/]*\.app|/macOS Install Data|/Library/Updates @@ Bộ cài/bản cập nhật macOS đã tải - xoá được nếu không cần cài lại
r @@ /AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime @@ Runtime Simulator iOS đã tải - xoá runtime không dùng ở Xcode > Settings > Platforms (không xoá tay)
k @@ /System/Library/AssetsV2 @@ Tài sản hệ thống (model Apple Intelligence, font, từ điển, bản cập nhật) - macOS tự quản lý, không xoá tay
r @@ /Library/Developer/CoreSimulator @@ Simulator iOS/watchOS - `xcrun simctl delete unavailable`, xoá runtime không dùng ở Xcode > Settings > Platforms
s @@ /Library/Developer/Xcode/DerivedData @@ Xcode DerivedData - xoá được, build lại sẽ tự tạo
s @@ /Library/Developer/Xcode/(iOS|watchOS|tvOS|visionOS) DeviceSupport @@ Symbol thiết bị của Xcode - xoá được, tải lại khi cắm máy
r @@ /Library/Developer/Xcode/Archives @@ Xcode Archives - giữ nếu cần symbolicate bản đã phát hành
k @@ /Library/Developer/CommandLineTools @@ Command Line Tools - thành phần hệ thống, gỡ bằng `sudo rm -rf /Library/Developer/CommandLineTools` nếu đã cài Xcode
r @@ /Library/Application Support/MobileSync/Backup @@ Backup iPhone/iPad - xoá backup cũ trong Finder
r @@ /Library/Containers/com\.docker\.docker|/\.docker(/|$)|/Docker\.raw|/Docker\.qcow2 @@ Docker Desktop - `docker system prune -a`, thu nhỏ đĩa ảo trong Settings > Resources
r @@ /node_modules @@ node_modules - xoá ở project không dùng (npx npkill)
s @@ /\.npm(/|$)|/\.yarn/berry|/\.cache/yarn|/Library/Caches/Yarn|/\.pnpm-store|/Library/pnpm|/\.bun/install/cache @@ Cache package JS - `npm cache clean --force` / `pnpm store prune`
s @@ /OptGuideOnDeviceModel|/optimization_guide_model_store @@ Model AI on-device của Chrome - xoá được, Chrome tự tải lại
s @@ /Library/Caches/Homebrew @@ Cache tải về của Homebrew - `brew cleanup --prune=all`
r @@ /opt/homebrew|/usr/local/(Cellar|Homebrew|opt|lib) @@ Homebrew - `brew autoremove`, `brew uninstall` formula không dùng
r @@ /\.m2/repository|/\.rustup @@ Maven local repo (chứa artifact `mvn install` không tải lại được) / toolchain Rust - xem lại trước khi xoá
s @@ /\.gradle/caches|/\.nuget|/\.cargo/registry|/go/pkg|/\.pub-cache|/\.cocoapods|/Library/Caches/(CocoaPods|go-build|pip|org\.swift\.swiftpm) @@ Cache build/dependency - xoá được, sẽ tải lại
r @@ /\.ollama|/huggingface|/\.cache/(lm-studio|torch)|/\.lmstudio @@ Model AI - xoá model không dùng
s @@ /Library/Logs/DiagnosticReports|/Library/Logs/CrashReporter|/CrashReporter @@ Báo cáo crash - xoá được
r @@ /\.vscode|/Library/Application Support/(Code|Cursor)/ @@ VS Code/Cursor - CachedData, workspaceStorage, extension không dùng xoá được
s @@ /(Code Cache|GPUCache|ShaderCache|GrShaderCache|DawnCache|Cache_Data|CacheStorage)(/|$) @@ Cache trình duyệt/Electron - xoá được
r @@ /Library/Application Support/(Google/Chrome|Microsoft Edge|BraveSoftware|Firefox|Arc)(/|$) @@ Dữ liệu trình duyệt - clear cache/profile cũ
r @@ /Library/Application Support/(Slack|discord|zoom\.us|Microsoft Teams)|/Library/Containers/com\.microsoft\.teams @@ Cache chat/meeting app - clear cache trong app
r @@ /Library/Messages|/Library/Mail|/Library/Containers/com\.apple\.mail @@ Mail/iMessage - xoá tệp đính kèm cũ trong app
r @@ \.photoslibrary|/Library/Containers/com\.apple\.Photos @@ Thư viện Ảnh - bật "Optimize Mac Storage" hoặc dọn trong app Ảnh
r @@ /Library/Mobile Documents|/Library/CloudStorage|/OneDrive|/Dropbox|/Google Drive @@ iCloud/OneDrive/Dropbox - chuyển sang chỉ-online ("Remove Download")
r @@ /Downloads(/|$) @@ Downloads - kiểm tra file tải về
r @@ /\.android|/Library/Android/sdk|/Android/Sdk @@ Android SDK/AVD - xoá system image, emulator không dùng
r @@ /miniconda|/anaconda|/\.conda|/\.pyenv|/\.?venv(/|$) @@ Python env - `conda clean -a`, xoá env không dùng (tạo lại bằng pip install)
r @@ /Adobe|/Steam/steamapps|/Epic Games @@ Adobe/game - gỡ hoặc dọn cache trong ứng dụng
r @@ /\.git(/|$) @@ Lịch sử git - `git gc --aggressive`, hoặc clone nông (--depth 1)
s @@ /private/tmp|/private/var/tmp @@ Temp - xoá được (đóng ứng dụng trước)
r @@ /private/var/folders @@ Temp/cache hệ thống theo người dùng - đóng ứng dụng rồi mới xoá phần cũ (`--clean-items temp` chỉ xoá mục đã cũ), hoặc khởi động lại để macOS tự dọn
s @@ /Library/Logs(/|$)|/private/var/log @@ Log - xoá được
s @@ /Library/Caches(/|$)|/\.cache(/|$) @@ Cache ứng dụng - thường xoá được
r @@ /Applications/[^/]+\.app$ @@ Ứng dụng - kéo vào Thùng rác (hoặc dùng uninstaller của app) nếu không dùng
MORNINTOR_HINTS_EOF
}
write_embedded

# ---------------------------------------------------------------- tiện ích
fmt_kb() {
    awk -v k="$1" 'BEGIN {
        if (k < 0) k = -k
        v = k / 1024
        if (v < 1024) { printf "%.0f MB", v; exit }
        v = v / 1024
        if (v < 1024) { printf "%.1f GB", v; exit }
        printf "%.1f TB", v / 1024
    }'
}

# "tổng_KB trống_KB" của ổ chứa đường dẫn
disk_kb() { df -k "$1" 2>/dev/null | awk 'NR == 2 { print $2, $4 }'; }
DISK_PATH="/System/Volumes/Data"
[ -d "$DISK_PATH" ] || DISK_PATH="/"
if [ ${#SCAN_PATHS[@]} -gt 0 ] && [ -d "${SCAN_PATHS[0]}" ]; then DISK_PATH="${SCAN_PATHS[0]}"; fi

# ---------------------------------------------------------------- dọn dẹp (chỉ chạy khi có --clean)
# Chỉ xoá bên trong thư mục của chính người dùng (~, $TMPDIR, /tmp). Mục nào cũng tự tạo lại được (cache/log/temp).
CLEAN_ALL="temp npm chrome-model firefox-cache homebrew-cache devcache build-cache xcode-cache browser-cache user-caches user-logs trash"
CLEAN_DEFAULT="temp npm chrome-model firefox-cache homebrew-cache"

USER_TMP=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)
USER_TMP=${USER_TMP%/}
case "$USER_TMP" in
    /var/folders/*/*/T|/private/var/folders/*/*/T) [ -d "$USER_TMP" ] && [ "$(stat -f %u "$USER_TMP" 2>/dev/null)" = "$UID_NUM" ] || USER_TMP="" ;;
    *) USER_TMP="" ;;
esac
TMP_PHYS=""
[ -z "$USER_TMP" ] || TMP_PHYS=$(cd -P -- "$USER_TMP" 2>/dev/null && pwd -P)
[ -n "$TMP_PHYS" ] || USER_TMP=""

clean_name() {
    case "$1" in
        temp) echo 'Temp ($TMPDIR và /tmp: mục của bạn mà cả cây không được sửa từ 3 ngày)' ;;
        npm) echo 'Cache npm' ;;
        chrome-model) echo 'Model AI on-device của Chrome' ;;
        firefox-cache) echo 'Cache Firefox' ;;
        homebrew-cache) echo 'Cache tải về của Homebrew' ;;
        devcache) echo 'Cache công cụ test (Selenium, Puppeteer, Playwright, Cypress, node-gyp)' ;;
        build-cache) echo 'Cache build (Gradle, NuGet, Cargo, CocoaPods, SwiftPM, Go, pip, Yarn; không gồm Maven)' ;;
        xcode-cache) echo 'Cache Xcode (DerivedData, DeviceSupport, CoreSimulator/Caches)' ;;
        browser-cache) echo 'Cache Chrome/Edge/Brave (Cache, Code Cache, GPUCache)' ;;
        user-caches) echo "Cache ứng dụng cũ (~/Library/Caches: mục mà cả cây không được sửa từ $OLDER_THAN_DAYS ngày)" ;;
        user-logs) echo "Log và báo cáo crash cũ (~/Library/Logs: file không sửa từ $OLDER_THAN_DAYS ngày)" ;;
        trash) echo 'Thùng rác (~/.Trash)' ;;
    esac
}

# cách dọn: dir = xoá hết nội dung thư mục; entries = chỉ xoá mục con trực tiếp mà CẢ CÂY của nó không được sửa từ N ngày
# (không bao giờ xoá lẻ file trong một cây đang dùng); files = chỉ xoá file không được sửa từ N ngày (log)
clean_mode() {
    case "$1" in
        temp|user-caches) echo entries ;;
        user-logs) echo files ;;
        *) echo dir ;;
    esac
}

# số ngày cho các mục entries/files; rỗng với mục dir
clean_days() {
    case "$1" in
        temp) echo 3 ;;
        user-caches|user-logs) echo "$OLDER_THAN_DAYS" ;;
        *) echo "" ;;
    esac
}

# đường dẫn có ký tự điều khiển (vd. xuống dòng) bị bỏ: danh sách đi theo từng dòng nên không an toàn
emit_dir() {
    case "$1" in *[[:cntrl:]]*) return 0 ;; esac
    [ -d "$1" ] && printf '%s\n' "$1"
    return 0
}

# thư mục gốc cần dọn của từng mục (mỗi dòng một đường dẫn, chỉ in thư mục có thật)
clean_targets() {
    local h="$HOME" d n p
    case "$1" in
        temp)
            [ -n "$USER_TMP" ] && emit_dir "$USER_TMP"
            emit_dir /private/tmp ;;
        npm)
            emit_dir "$h/.npm/_cacache"
            emit_dir "$h/.npm/_logs" ;;
        chrome-model)
            for d in "$h/Library/Application Support/Google"/Chrome*; do
                for n in OptGuideOnDeviceModel optimization_guide_model_store; do emit_dir "$d/$n"; done
            done ;;
        firefox-cache) emit_dir "$h/Library/Caches/Firefox" ;;
        homebrew-cache) emit_dir "$h/Library/Caches/Homebrew" ;;
        devcache)
            for n in .cache/selenium .cache/puppeteer .cache/ms-playwright .cache/node-gyp Library/Caches/ms-playwright Library/Caches/Cypress Library/Caches/node-gyp; do
                emit_dir "$h/$n"
            done ;;
        build-cache)
            for n in .gradle/caches .nuget/packages .cargo/registry/cache Library/Caches/CocoaPods Library/Caches/org.swift.swiftpm Library/Caches/go-build Library/Caches/pip Library/Caches/Yarn; do
                emit_dir "$h/$n"
            done ;;
        xcode-cache)
            emit_dir "$h/Library/Developer/Xcode/DerivedData"
            for d in "$h/Library/Developer/Xcode"/*" DeviceSupport"; do emit_dir "$d"; done
            emit_dir "$h/Library/Developer/CoreSimulator/Caches" ;;
        browser-cache)
            for n in "Google/Chrome" "Microsoft Edge" "BraveSoftware" "com.operasoftware.Opera"; do emit_dir "$h/Library/Caches/$n"; done
            for d in "$h/Library/Application Support/Google/Chrome" "$h/Library/Application Support/Microsoft Edge" "$h/Library/Application Support/BraveSoftware/Brave-Browser"; do
                [ -d "$d" ] || continue
                find "$d" -maxdepth 3 -type d \( -name 'Code Cache' -o -name GPUCache -o -name ShaderCache -o -name GrShaderCache -o -name DawnCache \) -print0 2>/dev/null |
                    while IFS= read -r -d '' p; do emit_dir "$p"; done
            done ;;
        user-caches) emit_dir "$h/Library/Caches" ;;
        user-logs) emit_dir "$h/Library/Logs" ;;
        trash) emit_dir "$h/.Trash" ;;
    esac
}

# chốt chặn: chỉ dọn thư mục thật nằm HẸP bên trong ~ , $TMPDIR của người dùng hoặc /private/tmp.
# Đường dẫn vật lý (đã giải symlink ở MỌI cấp) phải khớp đúng đường dẫn dự kiến, nên symlink ở bất kỳ cấp nào đều bị từ chối.
# Thành công thì đặt SAFE_PATH = đường dẫn vật lý; mọi thao tác xoá dùng SAFE_PATH.
safe_target() {
    local p="$1" ph rest
    SAFE_PATH=""
    [ -n "$p" ] || return 1
    case "$p" in *[[:cntrl:]]*) return 1 ;; esac
    case "$p" in /*) ;; *) return 1 ;; esac
    [ -d "$p" ] && [ ! -L "$p" ] || return 1
    ph=$(cd -P -- "$p" 2>/dev/null && pwd -P) || return 1
    case "$p" in
        "$HOME"/?*)
            rest=${p#"$HOME"}
            [ "$ph" = "$HOME_PHYS$rest" ] || return 1 ;;
        /private/tmp)
            [ "$ph" = "/private/tmp" ] || return 1 ;;
        *)
            if [ -n "$USER_TMP" ] && [ "$p" = "$USER_TMP" ] && [ "$ph" = "$TMP_PHYS" ]; then :; else return 1; fi ;;
    esac
    case "$ph" in *[[:cntrl:]]*) return 1 ;; esac
    SAFE_PATH="$ph"
    return 0
}

# các mục con trực tiếp của thư mục $1 mà TOÀN BỘ cây của chúng thuộc về bạn và không file nào được sửa trong $2 ngày qua
# (xuất dạng NUL). Mục nằm trên ổ khác (mount point) và dấu vết RAT axios (để lại làm bằng chứng) bị bỏ qua.
old_entries() {
    local t="$1" mins=$(( $2 * 1440 )) dev e name
    dev=$(stat -f %d "$t" 2>/dev/null) || return 0
    find "$t" -mindepth 1 -maxdepth 1 -user "$UID_NUM" -mmin +"$mins" -print0 2>/dev/null |
        while IFS= read -r -d '' e; do
            [ "$(stat -f %d "$e" 2>/dev/null)" = "$dev" ] || continue
            name=${e##*/}
            case "$name" in
                6202033*|.[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9].scpt) continue ;;
            esac
            if [ -d "$e" ] && [ ! -L "$e" ]; then
                [ -z "$(find "$e" -xdev \( -mmin -"$mins" -o ! -user "$UID_NUM" \) -print -quit 2>/dev/null)" ] || continue
            fi
            printf '%s\0' "$e"
        done
}

# "KB số_file" của các mục entries / files
entries_stats() {
    local e
    old_entries "$1" "$2" | while IFS= read -r -d '' e; do
        find "$e" -xdev -type f -exec stat -f '%b' {} + 2>/dev/null
    done | awk '{ s += $1; n++ } END { printf "%d %d", s / 2, n }'
}
files_stats() {
    find "$1" -xdev -type f -user "$UID_NUM" -mmin +$(( $2 * 1440 )) -exec stat -f '%b' {} + 2>/dev/null |
        awk '{ s += $1; n++ } END { printf "%d %d", s / 2, n }'
}

# đo một mục: đặt R_KB, R_FILES, R_FOUND (số thư mục hợp lệ), R_DENIED (số thư mục không đọc được)
measure_item() {
    local key="$1" days mode t out k f
    days=$(clean_days "$key")
    mode=$(clean_mode "$key")
    R_KB=0; R_FILES=0; R_FOUND=0; R_DENIED=0
    while IFS= read -r t; do
        safe_target "$t" || continue
        t=$SAFE_PATH
        R_FOUND=$((R_FOUND + 1))
        if ! ls -A "$t" >/dev/null 2>&1; then R_DENIED=$((R_DENIED + 1)); continue; fi
        case "$mode" in
            entries) out=$(entries_stats "$t" "$days") ;;
            files) out=$(files_stats "$t" "$days") ;;
            *) out="$(du -skx -- "$t" 2>/dev/null | awk '{ printf "%d", $1 }') $(find "$t" -xdev -type f 2>/dev/null | wc -l | tr -d ' ')" ;;
        esac
        k=${out% *}; f=${out#* }
        is_uint "$k" || k=0
        is_uint "$f" || f=0
        R_KB=$((R_KB + k))
        R_FILES=$((R_FILES + f))
    done < <(clean_targets "$key")
}

apply_item() {
    local key="$1" days mode t e
    days=$(clean_days "$key")
    mode=$(clean_mode "$key")
    while IFS= read -r t; do
        safe_target "$t" || continue
        t=$SAFE_PATH
        case "$mode" in
            entries) old_entries "$t" "$days" | while IFS= read -r -d '' e; do find "$e" -xdev -delete 2>/dev/null; done ;;
            files) find "$t" -xdev -type f -user "$UID_NUM" -mmin +$(( days * 1440 )) -delete 2>/dev/null ;;
            *) find "$t" -xdev -mindepth 1 -delete 2>/dev/null ;;
        esac
    done < <(clean_targets "$key")
    return 0
}

# đặt CLEAN_KEYS (theo thứ tự danh mục). Gọi trong shell chính (không dùng $(...)) để die dừng được cả script.
resolve_clean_keys() {
    local sel k out=""
    CLEAN_KEYS=""
    if [ -z "$CLEAN_ITEMS" ]; then CLEAN_KEYS="$CLEAN_DEFAULT"; return 0; fi
    sel=" "
    for k in $(printf '%s' "$CLEAN_ITEMS" | tr ',' ' '); do
        case "$k" in
            all) sel=" $CLEAN_ALL " ;;
            *)
                case " $CLEAN_ALL " in
                    *" $k "*) sel="$sel$k " ;;
                    *) die "Mục dọn không có: $k (có: $CLEAN_ALL, all)" ;;
                esac ;;
        esac
    done
    for k in $CLEAN_ALL; do
        case "$sel" in *" $k "*) out="$out $k" ;; esac
    done
    CLEAN_KEYS="$out"
}

clean_status_plan() {
    if [ "$R_FOUND" -eq 0 ]; then echo 'không có thư mục này'; return; fi
    if [ "$R_DENIED" -gt 0 ] && [ "$R_KB" -eq 0 ]; then echo 'không đọc được (cấp Full Disk Access cho Terminal)'; return; fi
    if [ "$R_KB" -eq 0 ]; then echo 'không có gì để dọn'; return; fi
    echo 'sẽ xoá'
}

run_clean() {
    local keys key name before_kb files after_kb freed status sum=0 ans free_before free_after dk
    keys=$CLEAN_KEYS
    dk=$(disk_kb "$DISK_PATH"); free_before=${dk#* }
    is_uint "$free_before" || free_before=0
    : >"$WORK/clean.tsv"

    if [ "$DRY_RUN" -eq 1 ] || [ "$YES" -eq 0 ]; then
        say 'Đang đo dung lượng có thể dọn...'
        say ''
        for key in $keys; do
            name=$(clean_name "$key")
            measure_item "$key"
            status=$(clean_status_plan)
            printf '  %-10s %s\n' "$(fmt_kb "$R_KB")" "$name - $status"
            sum=$((sum + R_KB))
            printf '%s\t%s\t%s\t%s\n' "$name" "$R_KB" "$R_FILES" "$status" >>"$WORK/clean.tsv"
        done
        say "  Tổng có thể giải phóng: $(fmt_kb "$sum")"
        say ''
        if [ "$DRY_RUN" -eq 1 ]; then
            printf 'dry=1\ndrive=/\nfree_before_kb=%s\nfree_after_kb=%s\n' "$free_before" "$free_before" >"$WORK/clean.meta"
            return 0
        fi
        printf '%s' 'Xoá các mục trên? Hãy đóng các ứng dụng liên quan (trình duyệt, Xcode...) trước (y/N): ' >&2
        ans=""
        if [ -t 0 ]; then
            read -r ans || ans="?EOF"
        else
            # chạy qua pipe (curl ... | bash): hỏi trực tiếp trên terminal
            { read -r ans </dev/tty; } 2>/dev/null || ans="?EOF"
        fi
        if [ "$ans" = "?EOF" ]; then
            printf '\n' >&2
            die "Không hỏi xác nhận được (chạy không tương tác). Bỏ --ask để xoá luôn không hỏi."
        fi
        case "$ans" in
            y|Y|yes|YES|Yes) ;;
            *) say 'Đã huỷ dọn dẹp.'; rm -f "$WORK/clean.tsv" "$WORK/clean.meta"; return 0 ;;
        esac
    fi

    say 'Đang dọn...'
    : >"$WORK/clean.tsv"
    sum=0
    for key in $keys; do
        name=$(clean_name "$key")
        measure_item "$key"
        before_kb=$R_KB; files=$R_FILES
        local found=$R_FOUND denied=$R_DENIED
        if [ "$found" -gt 0 ] && [ "$before_kb" -gt 0 ]; then
            apply_item "$key"
            measure_item "$key"
            after_kb=$R_KB
        else
            after_kb=$before_kb
        fi
        freed=$((before_kb - after_kb))
        [ "$freed" -ge 0 ] || freed=0
        if [ "$found" -eq 0 ]; then status='không có thư mục này'
        elif [ "$denied" -gt 0 ] && [ "$before_kb" -eq 0 ]; then status='không đọc được (cấp Full Disk Access cho Terminal)'
        elif [ "$before_kb" -eq 0 ]; then status='không có gì để dọn'
        elif [ "$after_kb" -gt 0 ]; then status="đã dọn, còn lại $(fmt_kb "$after_kb") (đang được dùng hoặc không đủ quyền)"
        else status='đã dọn'
        fi
        printf '  %-10s %s\n' "$(fmt_kb "$freed")" "$name - $status"
        sum=$((sum + freed))
        printf '%s\t%s\t%s\t%s\n' "$name" "$freed" "$files" "$status" >>"$WORK/clean.tsv"
    done
    dk=$(disk_kb "$DISK_PATH"); free_after=${dk#* }
    is_uint "$free_after" || free_after=0
    say "Đã giải phóng $(fmt_kb "$sum"). Ổ trống $(fmt_kb "$free_before") -> $(fmt_kb "$free_after")"
    printf 'dry=0\ndrive=/\nfree_before_kb=%s\nfree_after_kb=%s\n' "$free_before" "$free_after" >"$WORK/clean.meta"
}

# ---------------------------------------------------------------- axios: dấu vết RAT (chỉ đọc)
# Theo Datadog Security Labs và Elastic Security Labs về đợt tấn công axios 31/03/2026. Không thấy chưa chứng minh máy sạch: mã độc tự xoá một phần dấu vết.
check_ioc() {
    local f="$WORK/ioc.txt" d p mond
    : >"$f"
    # tên ghép từ hai nửa để chính script này không bị khớp khi tìm theo tên tiến trình
    mond="/Library/Caches/com.apple.act.""mond"
    [ -e "$mond" ] && printf 'File: %s\n' "$mond" >>"$f"
    for d in "$USER_TMP" "${TMPDIR%/}" /private/tmp /private/var/tmp; do
        [ -n "$d" ] && [ -d "$d" ] || continue
        for p in "$d"/6202033*; do
            [ -e "$p" ] && printf 'File: %s\n' "$p" >>"$f"
        done
        for p in "$d"/.[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9].scpt; do
            [ -e "$p" ] && printf 'File (nghi vấn, AppleScript ẩn): %s\n' "$p" >>"$f"
        done
    done
    ps -axo comm= 2>/dev/null | grep -F -- "$mond" | head -3 | while IFS= read -r p; do printf 'Tiến trình: %s\n' "$p" >>"$f"; done
    lsof -nP -i 2>/dev/null | grep -F -- '142.11.206.73' | head -3 | while IFS= read -r p; do printf 'Kết nối tới máy chủ C2: %s\n' "$p" >>"$f"; done
    sort -u "$f" -o "$f" 2>/dev/null
    return 0
}

# ---------------------------------------------------------------- upload report + trang QR (--upload)
upload_report() {
    local file="$1" remote="$2" resp code body url
    cp -- "$file" "$WORK/upload.html" || return 1
    resp=$(curl -sS --max-time 300 -w $'\n%{http_code}' \
        -F "file_0=@$WORK/upload.html;type=text/html;filename=report.html" \
        -F "path_0=$remote" \
        "${UPLOAD_URL%/}/api/upload" 2>&1) || { warn "curl lỗi: $resp"; return 1; }
    code=${resp##*$'\n'}
    body=${resp%$'\n'*}
    case "$code" in 2??) ;; *) warn "máy chủ trả về $code: $body"; return 1 ;; esac
    url=$(printf '%s' "$body" | /usr/bin/perl -MJSON::PP -e 'local $/; my $d = eval { decode_json(<STDIN>) }; print $d->{files}[0]{url} if $d && ref $d->{files} eq "ARRAY" && ref $d->{files}[0] eq "HASH";' 2>/dev/null)
    case "$url" in https://*) ;; *) warn "phản hồi không có link hợp lệ: $body"; return 1 ;; esac
    UPLOADED_URL="$url"
    return 0
}

# In mã QR của link ngay trên terminal để quét bằng điện thoại; bỏ qua nếu đầu ra không phải terminal
show_qr_terminal() {
    local size rows cols
    [ -t 1 ] || return 0
    case "${TERM:-dumb}" in dumb) return 0 ;; esac
    # kích thước thật của cửa sổ (tput trong $(...) chỉ trả về mặc định 80x24); không đọc được thì 0 = không kiểm tra
    size=$(stty size </dev/tty 2>/dev/null)
    rows=${size%% *}; cols=${size##* }
    case "$rows" in ''|*[!0-9]*) rows=0 ;; esac
    case "$cols" in ''|*[!0-9]*) cols=0 ;; esac
    say ''
    say 'Quét mã QR bằng điện thoại để mở report:'
    /usr/bin/perl "$WORK/scan.pl" qrtext --url "$1" --cols "$cols" --rows "$rows" || warn "Không in được mã QR."
    say ''
}

open_files() {
    local f
    for f in "$@"; do
        if [ -d "/Applications/Google Chrome.app" ] || [ -d "$HOME/Applications/Google Chrome.app" ]; then
            open -a "Google Chrome" "$f" || warn "Không mở được trình duyệt."
        else
            open "$f" || warn "Không mở được trình duyệt."
        fi
        sleep 1
    done
}

# ---------------------------------------------------------------- main
RUN_DATE=$(date '+%Y-%m-%d')
RUN_STAMP=$(date '+%Y-%m-%d_%H%M%S')
RUN_TITLE_TIME=$(date '+%Y-%m-%d %H:%M')

# tên mục dọn sai thì dừng ngay, trước mọi thao tác
if [ "$CLEAN" -eq 1 ]; then resolve_clean_keys; fi

# nói rõ các bước sẽ làm (mặc định có xoá và upload)
STEPS=""
if [ "$CLEAN" -eq 1 ]; then
    if [ "$DRY_RUN" -eq 1 ]; then STEPS="đo thử dọn dẹp (không xoá)"
    elif [ "$YES" -eq 1 ]; then STEPS="dọn dẹp (xoá luôn không hỏi)"
    else STEPS="dọn dẹp (sẽ hỏi y/N)"; fi
fi
[ "$NO_SCAN" -eq 1 ] || STEPS="${STEPS:+$STEPS, }quét ổ đĩa"
[ "$UPLOAD" -eq 0 ] || STEPS="${STEPS:+$STEPS, }upload report"
[ "$OPEN" -eq 0 ] || STEPS="${STEPS:+$STEPS, }mở report"
say "Mornintor: $STEPS. (tắt bớt bằng --no-clean --no-upload --no-open, xem --help)"

if [ "$NO_SCAN" -eq 0 ]; then check_ioc; fi

# dọn dẹp chạy TRƯỚC khi quét: report và snapshot phản ánh trạng thái sau khi dọn
if [ "$CLEAN" -eq 1 ]; then
    run_clean
fi

HAVE_CLEAN=0
[ -f "$WORK/clean.meta" ] && [ -f "$WORK/clean.tsv" ] && HAVE_CLEAN=1

OUT_FILE=""
if [ "$NO_SCAN" -eq 1 ]; then
    if [ "$HAVE_CLEAN" -eq 0 ]; then
        say 'Không dọn gì nên không có report.'
        exit 0
    fi
    OUT_FILE="$OUT"
    [ -n "$OUT_FILE" ] || OUT_FILE="$STATE_DIR/reports/clean-$RUN_DATE.html"
    mkdir -p -- "$(dirname -- "$OUT_FILE")" || die "Không tạo được thư mục cho $OUT_FILE"
    /usr/bin/perl "$WORK/scan.pl" clean-only --out "$OUT_FILE" --title "Dọn dẹp ổ đĩa - $RUN_TITLE_TIME" \
        --clean-tsv "$WORK/clean.tsv" --clean-meta "$WORK/clean.meta" || die "Không dựng được report dọn dẹp."
    say "Report HTML: $OUT_FILE"
else
    dk=$(disk_kb "$DISK_PATH")
    TOTAL_KB=${dk% *}
    FREE_KB=${dk#* }
    is_uint "$TOTAL_KB" || TOTAL_KB=0
    is_uint "$FREE_KB" || FREE_KB=0
    PERL_ARGS=(scan --work "$WORK" --state-dir "$STATE_DIR" --app "$WORK/app.html" --hints "$WORK/hints.txt"
        --machine "$MACHINE" --total-kb "$TOTAL_KB" --free-kb "$FREE_KB" --drive / --workers "$WORKERS"
        --keep-kb "$KEEP_KB" --file-kb "$FILE_KB" --show-kb "$SHOW_KB" --ioc-file "$WORK/ioc.txt")
    for p in "${SCAN_PATHS[@]}"; do PERL_ARGS+=(--root "$p"); done
    [ -n "$OUT" ] && PERL_ARGS+=(--out "$OUT")
    [ -n "$VS" ] && PERL_ARGS+=(--vs "$VS")
    [ "$NO_SAVE" -eq 1 ] && PERL_ARGS+=(--no-save)
    [ "$HAVE_CLEAN" -eq 1 ] && PERL_ARGS+=(--clean-tsv "$WORK/clean.tsv" --clean-meta "$WORK/clean.meta")
    /usr/bin/perl "$WORK/scan.pl" "${PERL_ARGS[@]}" || die "Quét lỗi."
    OUT_FILE=$(cat "$WORK/report_path" 2>/dev/null)
    [ -n "$OUT_FILE" ] && [ -f "$OUT_FILE" ] || die "Không thấy file report."
fi

QR_FILE=""
if [ "$UPLOAD" -eq 1 ]; then
    UPLOADED_URL=""
    say 'Đang upload report...'
    if upload_report "$OUT_FILE" "mornintor/$SAFE_MACHINE/$RUN_STAMP.html"; then
        say "Report đã upload: $UPLOADED_URL"
        QR_FILE="$(dirname -- "$OUT_FILE")/qr-$RUN_STAMP.html"
        if /usr/bin/perl "$WORK/scan.pl" qr --template "$WORK/qr.html" --out "$QR_FILE" --url "$UPLOADED_URL" \
            --title "Report ổ đĩa - $RUN_DATE" --machine "$SAFE_MACHINE" --when "$RUN_TITLE_TIME"; then
            say "Trang QR (quét bằng điện thoại): $QR_FILE"
        else
            QR_FILE=""
            warn "Không tạo được trang QR."
        fi
        show_qr_terminal "$UPLOADED_URL"
    else
        warn "Không upload được report."
    fi
fi

if [ "$OPEN" -eq 1 ]; then
    # trang QR mở sau cùng để tab QR hiện lên trên
    if [ -n "$QR_FILE" ]; then open_files "$OUT_FILE" "$QR_FILE"; else open_files "$OUT_FILE"; fi
fi
printf '%s\n' "$OUT_FILE"
exit 0
