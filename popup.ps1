<#
  Jendela pop-up Pengingat Shalat, ditampilkan di monitor pilihan.
  Dipanggil oleh ShalatReminder.ps1:  popup.ps1 -Data <base64 JSON {Title, Body, Alarm, Screen, Seconds}>
  Screen: "secondary" (monitor non-utama bila ada, kalau tidak monitor utama), "primary", atau nama device (\\.\DISPLAY2)
#>
param([string]$Data, [string]$Title = 'Uji Pengingat Shalat', [string]$Body = 'Contoh pop-up', [switch]$Alarm,
      [string]$Screen = 'secondary', [int]$Seconds = 15, [string]$Image, [string]$SavePng)

if (-not $Data -and -not $Image) {   # uji manual: karakter acak dari folder karakter
    $pool = @(Get-ChildItem (Join-Path $PSScriptRoot 'karakter') -Filter *.png -ErrorAction SilentlyContinue)
    if ($pool.Count) { $Image = (Get-Random -InputObject $pool).FullName }
}

if ($Data) {
    $o = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Data)) | ConvertFrom-Json
    $Title = $o.Title; $Body = $o.Body; $Alarm = [bool]$o.Alarm; $Screen = $o.Screen; $Seconds = [int]$o.Seconds; $Image = $o.Image
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;
public static class Native {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(Point pt, uint flags);
    [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint x, out uint y);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
}
public class PopupForm : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get { var cp = base.CreateParams; cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008; return cp; } // NOACTIVATE | TOOLWINDOW | TOPMOST
    }
}
'@
[void][Native]::SetProcessDpiAwarenessContext([IntPtr]-4)   # per-monitor DPI v2: ukuran tajam di tiap monitor

# ---- pilih monitor
$screens = [System.Windows.Forms.Screen]::AllScreens
$target = $null
if ($Screen -like '\\.\*') { $target = $screens | Where-Object { $_.DeviceName -eq $Screen } | Select-Object -First 1 }
elseif ($Screen -eq 'secondary') { $target = $screens | Where-Object { -not $_.Primary } | Select-Object -First 1 }
if (-not $target) { $target = [System.Windows.Forms.Screen]::PrimaryScreen }
$wa = $target.WorkingArea

$dpiX = 96; $dpiY = 96
$mon = [Native]::MonitorFromPoint((New-Object System.Drawing.Point ($wa.X + $wa.Width / 2), ($wa.Y + $wa.Height / 2)), 2)
[void][Native]::GetDpiForMonitor($mon, 0, [ref]$dpiX, [ref]$dpiY)
$s = $dpiX / 96.0
function S([double]$v) { [int][Math]::Round($v * $s) }
function PxFont([string]$name, [double]$px, [System.Drawing.FontStyle]$style = 'Regular') {
    New-Object System.Drawing.Font($name, [single](S $px), $style, [System.Drawing.GraphicsUnit]::Pixel)
}

# ---- warna
$bg      = [System.Drawing.Color]::FromArgb(32, 32, 32)
$fg      = [System.Drawing.Color]::FromArgb(245, 245, 245)
$muted   = [System.Drawing.Color]::FromArgb(170, 170, 170)
$accent  = [System.Drawing.Color]::FromArgb(46, 160, 110)
$btnBg   = [System.Drawing.Color]::FromArgb(55, 55, 55)

# ---- jendela
$form = New-Object PopupForm
$form.FormBorderStyle = 'None'
$form.StartPosition   = 'Manual'
$form.TopMost         = $true
$form.ShowInTaskbar   = $false
$form.BackColor       = $bg
$form.Opacity         = 0
$width = S 460
$pad   = S 18

$bar = New-Object System.Windows.Forms.Panel
$bar.BackColor = $accent; $bar.SetBounds(0, 0, (S 5), (S 400))
$form.Controls.Add($bar)

# karakter (lingkaran) di kiri
$textX = $pad + (S 4)
$avatarBottom = 0
if ($Image -and (Test-Path $Image)) {
    # karakter full body: tinggi tetap, lebar mengikuti proporsi gambar (maks. 150 px)
    $src = [System.Drawing.Image]::FromFile($Image)
    $charH = S 150
    $charW = [int]($charH * $src.Width / $src.Height)
    if ($charW -gt (S 150)) { $charW = S 150; $charH = [int]($charW * $src.Height / $src.Width) }
    $bmp = New-Object System.Drawing.Bitmap $charW, $charH
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear($bg)
    $g.DrawImage($src, 0, 0, $charW, $charH)
    $g.Dispose(); $src.Dispose()
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Image = $bmp; $pic.SizeMode = 'Normal'
    $pic.SetBounds($textX, (S 12), $charW, $charH)
    $form.Controls.Add($pic)
    $avatarBottom = $pic.Bottom
    $textX = $pic.Right + (S 14)
}
$textW = $width - $textX - $pad - (S 14)

$app = New-Object System.Windows.Forms.Label
$app.Text = 'Pengingat Shalat'; $app.ForeColor = $accent; $app.Font = PxFont 'Segoe UI' 12 'Bold'
$app.AutoSize = $true; $app.Location = New-Object System.Drawing.Point $textX, (S 14)
$form.Controls.Add($app)

$x = New-Object System.Windows.Forms.Label
$x.Text = [string][char]0x2715; $x.ForeColor = $muted; $x.Font = PxFont 'Segoe UI' 13
$x.AutoSize = $true; $x.Cursor = 'Hand'; $x.Location = New-Object System.Drawing.Point ($width - (S 34)), (S 10)
$x.Add_Click({ $form.Close() })
$form.Controls.Add($x)

$t = New-Object System.Windows.Forms.Label
$t.Text = $Title; $t.ForeColor = $fg; $t.Font = PxFont 'Segoe UI Semibold' 19
$t.AutoSize = $true; $t.MaximumSize = New-Object System.Drawing.Size $textW, 0
$t.Location = New-Object System.Drawing.Point $textX, (S 36)
$form.Controls.Add($t)

$b = New-Object System.Windows.Forms.Label
$b.Text = $Body; $b.ForeColor = $muted; $b.Font = PxFont 'Segoe UI' 14
$b.AutoSize = $true; $b.MaximumSize = New-Object System.Drawing.Size $textW, 0
$form.Controls.Add($b)

$form.Width = $width
$b.Location = New-Object System.Drawing.Point $textX, ($t.Bottom + (S 6))
$bottom = [Math]::Max($b.Top + $b.PreferredHeight, $avatarBottom) + (S 16)

$snoozeTimer = New-Object System.Windows.Forms.Timer
if ($Alarm) {
    $mk = {
        param($text, $left, $w, $primary)
        $btn = New-Object System.Windows.Forms.Button
        $btn.Text = $text; $btn.FlatStyle = 'Flat'; $btn.FlatAppearance.BorderSize = 0
        $btn.BackColor = if ($primary) { $accent } else { $btnBg }; $btn.ForeColor = $fg
        $btn.Font = PxFont 'Segoe UI Semibold' 13; $btn.Cursor = 'Hand'
        $btn.SetBounds($left, $bottom, $w, (S 34))
        $form.Controls.Add($btn); $btn
    }
    $half = [int](($textW - (S 8)) / 2)
    $snooze = & $mk 'Tunda 5 menit' $textX $half $false
    $close  = & $mk 'Tutup' ($textX + $half + (S 8)) $half $true
    $close.Add_Click({ $form.Close() })
    $snoozeTimer.Interval = 5 * 60 * 1000
    $snoozeTimer.Add_Tick({ $snoozeTimer.Stop(); $form.Show(); $form.Opacity = 1; Play-Sound })
    $snooze.Add_Click({ $form.Hide(); $snoozeTimer.Start() })
    $bottom += (S 34) + (S 16)
}
$form.Height = $bottom

# beberapa pop-up sekaligus: ambil slot kosong agar tersusun ke atas, tidak bertumpuk
$slot = 0; $slotMutex = $null
for ($i = 0; $i -lt 6; $i++) {
    $m = New-Object System.Threading.Mutex($false, "Local\ShalatPopupSlot$i")
    if ($m.WaitOne(0)) { $slot = $i; $slotMutex = $m; break }
    $m.Dispose()
}
$offset = $slot * (S 180)
$form.Location = New-Object System.Drawing.Point ($wa.Right - $form.Width - (S 16)), ($wa.Bottom - $form.Height - (S 16) - $offset)

# garis tepi tipis
$form.Add_Paint({
    param($sender, $e)
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(70, 70, 70)), 1
    $e.Graphics.DrawRectangle($pen, 0, 0, $form.Width - 1, $form.Height - 1)
    $pen.Dispose()
})

function Play-Sound {
    $file = if ($Alarm) { "$env:WINDIR\Media\Alarm01.wav" } else { "$env:WINDIR\Media\Windows Notify System Generic.wav" }
    try {
        if (Test-Path $file) { (New-Object System.Media.SoundPlayer $file).Play() }
        else { [System.Media.SystemSounds]::Asterisk.Play() }
    } catch { }
}

$form.Add_Shown({
    if ($SavePng) { return }
    $pref = 2   # sudut membulat (Windows 11)
    [void][Native]::DwmSetWindowAttribute($form.Handle, 33, [ref]$pref, 4)
    Play-Sound
    $fade = New-Object System.Windows.Forms.Timer
    $fade.Interval = 15
    $fade.Add_Tick({ if ($form.Opacity -lt 1) { $form.Opacity += 0.08 } else { $this.Stop() } })
    $fade.Start()
    if (-not $Alarm -and $Seconds -gt 0) {
        $auto = New-Object System.Windows.Forms.Timer
        $auto.Interval = $Seconds * 1000
        $auto.Add_Tick({ $this.Stop(); $form.Close() })
        $auto.Start()
    }
})

if ($SavePng) {   # pratinjau: simpan tampilan sebagai gambar tanpa menampilkan jendela
    $form.Location = New-Object System.Drawing.Point -10000, -10000
    $form.Opacity = 1
    $form.Show()
    for ($i = 0; $i -lt 10; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    $shot = New-Object System.Drawing.Bitmap $form.Width, $form.Height
    $form.DrawToBitmap($shot, (New-Object System.Drawing.Rectangle 0, 0, $form.Width, $form.Height))
    $shot.Save($SavePng, [System.Drawing.Imaging.ImageFormat]::Png)
    exit 0
}

[System.Windows.Forms.Application]::Run($form)
