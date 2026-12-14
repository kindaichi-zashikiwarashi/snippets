# MouseJiggler.ps1
# 10秒ごとに、マウスを左右に約1mm（小刻みに）動かすツール
# Slack等の在席判定（システムアイドル時間）をリセットするため、
# 座標の書き換え(SetCursorPos)ではなく、実際の入力イベント(mouse_event)を注入します。
#
# 使い方:
#   PowerShell で次を実行 (オプションの一覧は --help で出る)
#     powershell -ExecutionPolicy Bypass -File .\MouseJiggler.ps1
#     powershell -ExecutionPolicy Bypass -File .\MouseJiggler.ps1 --help
#   止めるとき: Ctrl + C
#
# オプションの説明は、この下の Show-Options にまとめてある (--help と起動時の表示はそこから出る)

# PositionalBinding=$false: 名前の無い引数 (--help など) を数値のオプションに取り違えないため
[CmdletBinding(PositionalBinding = $false)]
param(
    [double]$IntervalSeconds = 10,
    [double]$DistanceCm      = 0.1,
    [int]$StepPixels         = 2,
    [int]$StepDelayMs        = 8,
    [switch]$Help,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

# Git Bash (mintty) から起動されたときは、日本語が化けないよう UTF-8 で出す
if ($env:MSYSTEM) {
    try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
}

# --- オプションの説明 (--help と起動時の表示は、ここから出す) ---
$OptionTable = @(
    @{ Name = "-IntervalSeconds"; Arg = "<秒>";     Default = "10";  Desc = "動かす間隔" },
    @{ Name = "-DistanceCm";      Arg = "<cm>";     Default = "0.1"; Desc = "左右に動かす距離" },
    @{ Name = "-StepPixels";      Arg = "<px>";     Default = "2";   Desc = "1歩の移動量。小さいほど小刻み" },
    @{ Name = "-StepDelayMs";     Arg = "<ミリ秒>"; Default = "8";   Desc = "1歩ごとの待ち時間" }
)

# 表示上の幅 (全角は 2 文字分) に合わせて、右を空白で埋める
function Format-Cell([string]$text, [int]$width) {
    $w = 0
    foreach ($ch in $text.ToCharArray()) { if ([int]$ch -ge 0x2E80) { $w += 2 } else { $w += 1 } }
    return $text + (" " * [math]::Max(1, $width - $w))
}

function Show-Options([hashtable]$current) {
    $head = "  " + (Format-Cell "オプション" 26)
    if ($current) { $head += Format-Cell "今回" 8 }
    $head += (Format-Cell "既定" 8) + "意味"
    Write-Host $head -ForegroundColor Cyan
    foreach ($o in $OptionTable) {
        $line = "  " + (Format-Cell ($o.Name + " " + $o.Arg) 26)
        if ($current) { $line += Format-Cell ([string]$current[$o.Name]) 8 }
        $line += (Format-Cell $o.Default 8) + $o.Desc
        Write-Host $line
    }
}

function Show-Help {
    Write-Host ""
    Write-Host "マウスジグラー: 一定の間隔でマウスを左右に少しだけ動かして、離席扱いになるのを防ぐ" -ForegroundColor Green
    Write-Host ""
    Write-Host "使い方:" -ForegroundColor Cyan
    Write-Host "  powershell -ExecutionPolicy Bypass -File .\MouseJiggler.ps1 [オプション]"
    Write-Host "  ./mousejiggler.sh [オプション]           (Git Bash から)"
    Write-Host "  MouseJiggler起動.bat [オプション]        (ダブルクリックなら既定のまま起動)"
    Write-Host ""
    Show-Options $null
    Write-Host ("  " + (Format-Cell "--help (-Help)" 34) + "この説明を出して終わる")
    Write-Host ""
    Write-Host "例:" -ForegroundColor Cyan
    Write-Host "  ./mousejiggler.sh -DistanceCm 0.5             少し大きく動かす"
    Write-Host "  ./mousejiggler.sh -IntervalSeconds 30         30 秒ごとにする"
    Write-Host "  ./mousejiggler.sh -StepPixels 1               もっと小刻みにする"
    Write-Host ""
    Write-Host "止めるとき: Ctrl + C"
    Write-Host ""
}

$helpWords = @("--help", "-help", "help", "-h", "/?", "-?")
$Rest = @($Rest | Where-Object { $_ })   # 何も無いときに $null が 1 つ入るのを除く
if ($Help -or ($Rest | Where-Object { $helpWords -contains $_.ToLower() })) {
    Show-Help
    exit 0
}
if ($Rest) {
    Write-Host ("知らないオプションがあります: " + ($Rest -join " ")) -ForegroundColor Red
    Show-Help
    exit 1
}
$bad = @()
if ($IntervalSeconds -le 0) { $bad += "-IntervalSeconds は 0 より大きい数にしてください" }
if ($DistanceCm -le 0)      { $bad += "-DistanceCm は 0 より大きい数にしてください" }
if ($StepPixels -lt 1)      { $bad += "-StepPixels は 1 以上にしてください" }
if ($StepDelayMs -lt 0)     { $bad += "-StepDelayMs は 0 以上にしてください" }
if ($bad) {
    $bad | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    Write-Host "オプションの一覧は --help で出ます。"
    exit 1
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Mouse {
    // 相対移動の実入力を注入する。これによりシステムアイドルタイマー
    // (GetLastInputInfo) がリセットされ、Slack等が在席と認識する。
    [DllImport("user32.dll")]
    public static extern void mouse_event(uint dwFlags, int dx, int dy, uint dwData, IntPtr dwExtraInfo);
    // 画面の水平方向DPIを取得（cm→px換算用）
    [DllImport("gdi32.dll")]
    public static extern int GetDeviceCaps(IntPtr hdc, int nIndex);
    [DllImport("user32.dll")]
    public static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
}
"@ -ErrorAction SilentlyContinue

$MOUSEEVENTF_MOVE = 0x0001  # 相対移動

# cm を ピクセル に換算（画面のDPIを使用、取得できなければ96dpiとみなす）
function Get-ScreenDpiX {
    try {
        $hdc = [Mouse]::GetDC([IntPtr]::Zero)
        # 88 = LOGPIXELSX
        $dpi = [Mouse]::GetDeviceCaps($hdc, 88)
        [Mouse]::ReleaseDC([IntPtr]::Zero, $hdc) | Out-Null
        if ($dpi -le 0) { return 96 }
        return $dpi
    } catch {
        return 96
    }
}

$dpiX = Get-ScreenDpiX
# 1インチ = 2.54cm。 距離(px) = cm / 2.54 * dpi
$distancePx = [int][math]::Round($DistanceCm / 2.54 * $dpiX)
if ($distancePx -lt 1) { $distancePx = 1 }

Write-Host "マウスジグラーを開始しました。" -ForegroundColor Green
Write-Host ("  実際の移動距離: 約 {0} px (画面の DPI={1})" -f $distancePx, $dpiX)
Write-Host "  方式: mouse_event (相対移動) で、システムのアイドル時間をリセットする"
Write-Host ""
Show-Options @{
    "-IntervalSeconds" = $IntervalSeconds; "-DistanceCm" = $DistanceCm
    "-StepPixels" = $StepPixels; "-StepDelayMs" = $StepDelayMs
}
Write-Host "  (変えるときは、起動時にオプションを付ける。説明は --help)"
Write-Host ""
Write-Host "止めるには Ctrl + C を押してください。" -ForegroundColor Yellow
Write-Host ""

# 指定方向に小刻みに相対移動するヘルパー（実入力を注入）
function Move-Smooth([int]$deltaX) {
    $sign = [math]::Sign($deltaX)
    $remaining = [math]::Abs($deltaX)
    $moved = 0
    while ($moved -lt $remaining) {
        $stepNow = [math]::Min($StepPixels, $remaining - $moved)
        $moved += $stepNow
        [Mouse]::mouse_event($MOUSEEVENTF_MOVE, ($sign * $stepNow), 0, 0, [IntPtr]::Zero)
        Start-Sleep -Milliseconds $StepDelayMs
    }
}

try {
    while ($true) {
        # 右へ小刻みに移動 → 元の位置へ小刻みに戻る（実入力なのでアイドル解除）
        Move-Smooth  $distancePx
        Move-Smooth (-$distancePx)
        Start-Sleep -Seconds $IntervalSeconds
    }
} finally {
    Write-Host ""
    Write-Host "マウスジグラーを停止しました。" -ForegroundColor Cyan
}
