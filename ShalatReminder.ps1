<#
  Pengingat Shalat - notifikasi waktu shalat yang mengikuti lokasi laptop.

  Pemakaian:
    powershell -ExecutionPolicy Bypass -File ShalatReminder.ps1          # jalan terus (mode latar)
    powershell -ExecutionPolicy Bypass -File ShalatReminder.ps1 -Show    # tampilkan jadwal hari ini
    powershell -ExecutionPolicy Bypass -File ShalatReminder.ps1 -Test    # kirim notifikasi uji

  Lokasi: Windows Location (WiFi/GPS) -> lokasi dari IP (cadangan) -> lokasi terakhir tersimpan.
  Perhitungan: metode Kemenag RI (Subuh 20 derajat, Isya 18 derajat, Ashar Syafi'i, ihtiyat 2 menit).
#>
param([switch]$Show, [switch]$Test, [Nullable[double]]$Lat, [Nullable[double]]$Lng, [Nullable[datetime]]$Date)

$ErrorActionPreference = 'Stop'
$AppId   = 'ShalatReminder'
$DataDir = Join-Path $env:LOCALAPPDATA 'ShalatReminder'
New-Item -ItemType Directory -Force $DataDir | Out-Null
$LogFile = Join-Path $DataDir 'log.txt'
$LocFile = Join-Path $DataDir 'last-location.json'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 200KB) { Remove-Item $LogFile -Force }
        Add-Content -Path $LogFile -Value ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $Message)
    } catch { }
}

# ---------------------------------------------------------------- konfigurasi
$Config = @{
    FajrAngle              = 20      # Kemenag RI
    IshaAngle              = 18
    AsrFactor              = 1       # 1 = Syafi'i, 2 = Hanafi
    IhtiyatMinutes         = 2
    ImsakMinutes           = 10      # Imsak = Subuh - 10 menit
    RemindBeforeMinutes    = 10      # 0 = tanpa pengingat sebelum waktu
    LocationRefreshMinutes = 30
    MovedThresholdKm       = 5
    UseIpFallback          = $true
    ShowStartupToast       = $true
    PopupScreen            = 'secondary'  # secondary = monitor ke-2 bila ada (kalau tidak, monitor 1) | primary | toast (notifikasi Windows biasa)
    UseCustomAppName       = $false  # true = notifikasi atas nama "Pengingat Shalat" (perlu Windows mengenali shortcut-nya)
    ManualLatitude         = $null   # isi untuk mengunci lokasi tertentu
    ManualLongitude        = $null
    ManualLabel            = $null
    Prayers                = @('Subuh', 'Dzuhur', 'Ashar', 'Maghrib', 'Isya')
}
$cfgPath = Join-Path $PSScriptRoot 'config.json'
if (Test-Path $cfgPath) {
    try {
        $json = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) { $Config[$p.Name] = $p.Value }
    } catch { Write-Log "config.json tidak valid: $_" }
}

# ---------------------------------------------------------------- matematika
function DSin([double]$d)  { [Math]::Sin($d * [Math]::PI / 180) }
function DCos([double]$d)  { [Math]::Cos($d * [Math]::PI / 180) }
function DTan([double]$d)  { [Math]::Tan($d * [Math]::PI / 180) }
function DArcSin([double]$x) { [Math]::Asin($x) * 180 / [Math]::PI }
function DArcCos([double]$x) { [Math]::Acos($x) * 180 / [Math]::PI }
function DArcTan2([double]$y, [double]$x) { [Math]::Atan2($y, $x) * 180 / [Math]::PI }
function DArcCot([double]$x) { [Math]::Atan(1 / $x) * 180 / [Math]::PI }
function ModFix([double]$a, [double]$b) { $a - $b * [Math]::Floor($a / $b) }

function Get-SunPosition([double]$jd) {
    $days = $jd - 2451545.0
    $g    = ModFix (357.529 + 0.98560028 * $days) 360
    $q    = ModFix (280.459 + 0.98564736 * $days) 360
    $L    = ModFix ($q + 1.915 * (DSin $g) + 0.020 * (DSin (2 * $g))) 360
    $e    = 23.439 - 0.00000036 * $days
    $ra   = (DArcTan2 ((DCos $e) * (DSin $L)) (DCos $L)) / 15
    @{
        Decl = DArcSin ((DSin $e) * (DSin $L))
        Eqt  = $q / 15 - (ModFix $ra 24)
    }
}

function Get-JulianDate([datetime]$Date) {
    $y = $Date.Year; $m = $Date.Month; $day = $Date.Day
    if ($m -le 2) { $y -= 1; $m += 12 }
    $a = [Math]::Floor($y / 100)
    $b = 2 - $a + [Math]::Floor($a / 4)
    [Math]::Floor(365.25 * ($y + 4716)) + [Math]::Floor(30.6001 * ($m + 1)) + $day + $b - 1524.5
}

function Get-MidDay([double]$jd, [double]$t) {
    ModFix (12 - (Get-SunPosition ($jd + $t)).Eqt) 24
}

function Get-AngleTime([double]$jd, [double]$lat, [double]$angle, [double]$t, [bool]$ccw) {
    $decl = (Get-SunPosition ($jd + $t)).Decl
    $noon = Get-MidDay $jd $t
    $x = (-(DSin $angle) - (DSin $decl) * (DSin $lat)) / ((DCos $decl) * (DCos $lat))
    if ([Math]::Abs($x) -gt 1) { return [double]::NaN }
    $span = (DArcCos $x) / 15
    if ($ccw) { $noon - $span } else { $noon + $span }
}

function Get-AsrTime([double]$jd, [double]$lat, [double]$factor, [double]$t) {
    $decl  = (Get-SunPosition ($jd + $t)).Decl
    $angle = -(DArcCot ($factor + (DTan ([Math]::Abs($lat - $decl)))))
    Get-AngleTime $jd $lat $angle $t $false
}

function Round-Minute([datetime]$dt, [switch]$Up) {
    $rem = $dt.Ticks % [TimeSpan]::TicksPerMinute
    $r = $dt.AddTicks(-$rem)
    if ($Up -and $rem -ne 0) { $r = $r.AddMinutes(1) }
    $r
}

function Get-PrayerTimes([datetime]$Date, [double]$Lat, [double]$Lng) {
    $jd = (Get-JulianDate $Date) - $Lng / (15 * 24)
    $h = @{
        Subuh   = Get-AngleTime $jd $Lat ([double]$Config.FajrAngle) (5 / 24) $true
        Terbit  = Get-AngleTime $jd $Lat 0.833 (6 / 24) $true
        Dzuhur  = Get-MidDay    $jd (12 / 24)
        Ashar   = Get-AsrTime   $jd $Lat ([double]$Config.AsrFactor) (13 / 24)
        Maghrib = Get-AngleTime $jd $Lat 0.833 (18 / 24) $false
        Isya    = Get-AngleTime $jd $Lat ([double]$Config.IshaAngle) (18 / 24) $false
    }
    # Lintang tinggi: matahari tidak turun cukup dalam -> pakai porsi malam
    $night = 24 + $h.Terbit - $h.Maghrib
    if ([double]::IsNaN($h.Subuh)) { $h.Subuh = $h.Terbit - $night * $Config.FajrAngle / 60 }
    if ([double]::IsNaN($h.Isya))  { $h.Isya  = $h.Maghrib + $night * $Config.IshaAngle / 60 }

    [TimeZoneInfo]::ClearCachedData()
    $base = [datetime]::SpecifyKind($Date.Date, [DateTimeKind]::Utc)
    $ih   = [double]$Config.IhtiyatMinutes
    $res  = [ordered]@{}
    foreach ($k in 'Subuh', 'Terbit', 'Dzuhur', 'Ashar', 'Maghrib', 'Isya') {
        $local = $base.AddHours($h[$k] - $Lng / 15).ToLocalTime()
        if ($k -eq 'Terbit') { $res[$k] = Round-Minute $local.AddMinutes(-$ih) }
        else                 { $res[$k] = Round-Minute $local.AddMinutes($ih) -Up }
    }
    $res.Insert(0, 'Imsak', $res.Subuh.AddMinutes(-[double]$Config.ImsakMinutes))
    $res
}

# ---------------------------------------------------------------- lokasi
function Get-DistanceKm($a, $b) {
    $dLat = ($b.Lat - $a.Lat) * [Math]::PI / 180
    $dLng = ($b.Lng - $a.Lng) * [Math]::PI / 180
    $x = [Math]::Pow([Math]::Sin($dLat / 2), 2) +
         (DCos $a.Lat) * (DCos $b.Lat) * [Math]::Pow([Math]::Sin($dLng / 2), 2)
    6371 * 2 * [Math]::Atan2([Math]::Sqrt($x), [Math]::Sqrt(1 - $x))
}

function Get-WindowsLocation {
    $w = $null
    try {
        Add-Type -AssemblyName System.Device
        $w = New-Object System.Device.Location.GeoCoordinateWatcher ([System.Device.Location.GeoPositionAccuracy]::High)
        [void]$w.TryStart($false, [TimeSpan]::FromSeconds(5))
        $deadline = (Get-Date).AddSeconds(20)
        while ((Get-Date) -lt $deadline) {
            $loc = $w.Position.Location
            if (-not $loc.IsUnknown) {
                return @{
                    Lat = $loc.Latitude; Lng = $loc.Longitude; Source = 'Windows'
                    Label = ('{0:N4}, {1:N4}' -f $loc.Latitude, $loc.Longitude)
                }
            }
            if ($w.Status -eq [System.Device.Location.GeoPositionStatus]::Disabled) {
                Write-Log 'Windows Location dimatikan / tidak diizinkan untuk aplikasi desktop'
                break
            }
            Start-Sleep -Milliseconds 500
        }
    } catch { Write-Log "Windows Location gagal: $_" }
    finally { if ($w) { $w.Stop(); $w.Dispose() } }
    $null
}

function Get-IpLocation {
    foreach ($url in 'https://ipwho.is/', 'https://ipapi.co/json/') {
        try {
            $r = Invoke-RestMethod -Uri $url -TimeoutSec 8 -UserAgent 'ShalatReminder/1.0'
            if ($null -ne $r.latitude -and $null -ne $r.longitude) {
                $label = (@($r.city, $r.region, $r.country) | Where-Object { $_ }) -join ', '
                return @{ Lat = [double]$r.latitude; Lng = [double]$r.longitude; Source = 'IP'; Label = $label }
            }
        } catch { Write-Log "Lokasi IP gagal ($url): $_" }
    }
    $null
}

function Resolve-Location {
    if ($null -ne $Config.ManualLatitude -and $null -ne $Config.ManualLongitude) {
        $label = if ($Config.ManualLabel) { $Config.ManualLabel } else { 'Lokasi manual' }
        return @{ Lat = [double]$Config.ManualLatitude; Lng = [double]$Config.ManualLongitude; Source = 'Manual'; Label = $label }
    }
    $loc = Get-WindowsLocation
    if (-not $loc -and $Config.UseIpFallback) { $loc = Get-IpLocation }
    if ($loc) {
        $loc | ConvertTo-Json | Set-Content -Path $LocFile -Encoding UTF8
        return $loc
    }
    if (Test-Path $LocFile) {
        $c = Get-Content $LocFile -Raw -Encoding UTF8 | ConvertFrom-Json
        return @{ Lat = [double]$c.Lat; Lng = [double]$c.Lng; Source = 'Tersimpan'; Label = $c.Label }
    }
    $null
}

# ---------------------------------------------------------------- notifikasi
$ShortcutCode = @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class AumidShortcut {
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class CShellLink { }
    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
    interface IShellLinkW {
        void GetPath(IntPtr f, int c, IntPtr fd, uint fl); void GetIDList(out IntPtr p); void SetIDList(IntPtr p);
        void GetDescription(IntPtr n, int c); void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string n);
        void GetWorkingDirectory(IntPtr d, int c); void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string d);
        void GetArguments(IntPtr a, int c); void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string a);
        void GetHotkey(out short h); void SetHotkey(short h); void GetShowCmd(out int s); void SetShowCmd(int s);
        void GetIconLocation(IntPtr p, int c, out int i); void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string p, int i);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string p, uint r); void Resolve(IntPtr h, uint f);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string f);
    }
    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PROPERTYKEY { public Guid fmtid; public uint pid; }
    [StructLayout(LayoutKind.Explicit, Size = 24)] struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    interface IPropertyStore {
        void GetCount(out uint c); void GetAt(uint i, out PROPERTYKEY k); void GetValue(ref PROPERTYKEY k, IntPtr v);
        void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v); void Commit();
    }
    public static void Create(string lnk, string target, string args, string workDir, string aumid, string desc) {
        var link = (IShellLinkW)new CShellLink();
        link.SetPath(target); link.SetArguments(args); link.SetWorkingDirectory(workDir); link.SetDescription(desc);
        var store = (IPropertyStore)link;
        var key = new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
        var pv = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(aumid) };
        try { store.SetValue(ref key, ref pv); store.Commit(); } finally { Marshal.FreeCoTaskMem(pv.p); }
        ((IPersistFile)link).Save(lnk, true);
    }
}
'@

function Register-AppId {
    # Windows hanya menampilkan notifikasi dari ID aplikasi yang punya shortcut di Start Menu
    $lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Pengingat Shalat.lnk'
    if (-not (Test-Path $lnk)) {
        try {
            Add-Type -TypeDefinition $ShortcutCode
            $vbs = Join-Path $PSScriptRoot 'start-hidden.vbs'
            [AumidShortcut]::Create($lnk, "$env:WINDIR\System32\wscript.exe", "`"$vbs`"", $PSScriptRoot, $AppId, 'Pengingat waktu shalat sesuai lokasi')
            Write-Log "Shortcut Start Menu dibuat: $lnk"
        } catch { Write-Log "Gagal membuat shortcut Start Menu: $_" }
    }

    $key = "HKCU:\Software\Classes\AppUserModelId\$AppId"
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    Set-ItemProperty -Path $key -Name DisplayName -Value 'Pengingat Shalat'
    $icon = Join-Path $PSScriptRoot 'icon.png'
    if (Test-Path $icon) { Set-ItemProperty -Path $key -Name IconUri -Value $icon }
}

$CuteMessages = @(
    'Yuk istirahat sebentar, ambil wudhu dulu ya~',
    'Sudah masuk waktunya. Jangan ditunda-tunda ya!',
    'Laptopnya ditinggal sebentar dulu, yuk shalat~',
    'Ayo shalat dulu, nanti lanjut lagi dengan semangat!',
    'Sebentar saja kok, yuk shalat dulu~'
)

# Gambar karakter: karakter\<Nama>.png (mis. Maghrib.png) kalau ada,
# kalau tidak dipilih acak dari semua PNG di folder karakter (mix).
$PrayerNames = 'Imsak', 'Subuh', 'Terbit', 'Dzuhur', 'Ashar', 'Maghrib', 'Isya'
function Get-CharacterImage([string]$Name) {
    $dir = Join-Path $PSScriptRoot 'karakter'
    if (-not (Test-Path $dir)) { return $null }
    if ($Name) {
        $specific = Join-Path $dir "$Name.png"
        if (Test-Path $specific) { return $specific }
    }
    $pool = @(Get-ChildItem $dir -Filter *.png | Where-Object { $_.BaseName -notin $PrayerNames })
    if ($pool.Count -eq 0) { return $null }
    (Get-Random -InputObject $pool).FullName
}

function Show-Toast([string]$Title, [string]$Body, [switch]$Alarm, [string]$Character) {
    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    $t = [Security.SecurityElement]::Escape($Title)
    $b = [Security.SecurityElement]::Escape($Body)
    $imgPath = Get-CharacterImage $Character
    $logo = if ($imgPath) { '<image placement="appLogoOverride" src="{0}"/>' -f [Security.SecurityElement]::Escape(([Uri]$imgPath).AbsoluteUri) } else { '' }
    if ($Alarm) {
        # scenario=reminder: tetap di layar sampai ditutup
        $xmlText = @"
<toast scenario="reminder">
  <visual><binding template="ToastGeneric"><text>$t</text><text>$b</text><text placement="attribution">Pengingat Shalat</text>$logo</binding></visual>
  <audio src="ms-winsoundevent:Notification.Reminder"/>
  <actions>
    <action content="Tunda" arguments="snooze" activationType="system"/>
    <action content="Tutup" arguments="dismiss" activationType="system"/>
  </actions>
</toast>
"@
    } else {
        $xmlText = @"
<toast>
  <visual><binding template="ToastGeneric"><text>$t</text><text>$b</text><text placement="attribution">Pengingat Shalat</text>$logo</binding></visual>
  <audio src="ms-winsoundevent:Notification.Default"/>
</toast>
"@
    }
    $usePopup = $Config.PopupScreen -and $Config.PopupScreen -ne 'toast'
    if ($usePopup) {
        try {
            $payload = @{ Title = $Title; Body = $Body; Alarm = [bool]$Alarm; Screen = [string]$Config.PopupScreen; Seconds = 15; Image = [string]$imgPath } | ConvertTo-Json -Compress
            $data = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
            $popup = Join-Path $PSScriptRoot 'popup.ps1'
            Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$popup`"", '-Data', $data)
        } catch { Write-Log "Gagal membuka pop-up: $_"; $usePopup = $false }
    }
    try {
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml($xmlText)
        $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
        if ($usePopup) { $toast.SuppressPopup = $true }   # hanya masuk Notification Center, tanpa banner di monitor utama
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($NotifierId).Show($toast)
        Write-Log "Notifikasi: $Title | $Body"
    } catch { Write-Log "Gagal menampilkan notifikasi: $_" }
}

function Get-NextPrayer($times, [datetime]$now) {
    foreach ($p in $Config.Prayers) {
        if ($times[$p] -gt $now) { return @{ Name = $p; Time = $times[$p] } }
    }
    $null
}

# ---------------------------------------------------------------- mode -Show / -Test
Register-AppId
$NotifierId = if ($Config.UseCustomAppName) { $AppId } else { '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe' }

if ($Show -or $Test) {
    if ($null -ne $Lat -and $null -ne $Lng) {
        $loc = @{ Lat = $Lat; Lng = $Lng; Source = 'Parameter'; Label = 'Koordinat diberikan' }
    } else {
        $loc = Resolve-Location
    }
    if (-not $loc) { Write-Host 'Lokasi tidak terdeteksi.'; exit 1 }
    $day = if ($Date) { $Date } else { Get-Date }
    $times = Get-PrayerTimes $day $loc.Lat $loc.Lng
    Write-Host ("Lokasi : {0}  (sumber: {1})" -f $loc.Label, $loc.Source)
    Write-Host ("Koordinat: {0:N5}, {1:N5}" -f $loc.Lat, $loc.Lng)
    Write-Host ("Tanggal: {0:dddd, dd MMMM yyyy}" -f $day)
    foreach ($k in $times.Keys) { Write-Host ("  {0,-8} {1:HH:mm}" -f $k, $times[$k]) }
    if ($Test) {
        $next = Get-NextPrayer $times (Get-Date)
        $info = if ($next) { "Berikutnya: {0} pukul {1:HH:mm}" -f $next.Name, $next.Time } else { 'Semua waktu shalat hari ini sudah lewat' }
        Show-Toast 'Uji Pengingat Shalat' "$info`n$(Get-Random -InputObject $CuteMessages)" -Alarm
    }
    exit 0
}

# ---------------------------------------------------------------- mode latar
$mutex = New-Object System.Threading.Mutex($false, 'Local\ShalatReminder')
if (-not $mutex.WaitOne(0)) { exit 0 }   # sudah ada yang berjalan

Write-Log 'Mulai'
$graceMinutes = 15                         # lewat dari ini (mis. laptop tidur) -> tidak dinotifikasi
$state = @{ Loc = $null; Day = $null; Times = $null; Fired = @{}; LastLocCheck = [datetime]::MinValue; Started = $false }

while ($true) {
    $now = Get-Date

    if (($now - $state.LastLocCheck).TotalMinutes -ge [double]$Config.LocationRefreshMinutes) {
        $state.LastLocCheck = $now
        $loc = Resolve-Location
        if ($loc) {
            $moved = $state.Loc -and ((Get-DistanceKm $state.Loc $loc) -ge [double]$Config.MovedThresholdKm)
            if (-not $state.Loc -or $moved) {
                Write-Log ("Lokasi: {0} ({1:N4}, {2:N4}) via {3}" -f $loc.Label, $loc.Lat, $loc.Lng, $loc.Source)
                $state.Loc = $loc
                $state.Day = $null
                if ($moved) {
                    $tmp  = Get-PrayerTimes $now $loc.Lat $loc.Lng
                    $next = Get-NextPrayer $tmp $now
                    $info = if ($next) { "Berikutnya {0} pukul {1:HH:mm}" -f $next.Name, $next.Time } else { '' }
                    Show-Toast 'Lokasi berubah - jadwal diperbarui' $info
                }
            }
        } else {
            Write-Log 'Lokasi belum terdeteksi, coba lagi 2 menit lagi'
            $state.LastLocCheck = $now.AddMinutes(2 - [double]$Config.LocationRefreshMinutes)
        }
    }

    if ($state.Loc -and $state.Day -ne $now.Date) {
        $state.Day   = $now.Date
        $state.Times = Get-PrayerTimes $now $state.Loc.Lat $state.Loc.Lng
        $state.Fired = @{}
        Write-Log ('Jadwal: ' + (($state.Times.Keys | ForEach-Object { '{0} {1:HH:mm}' -f $_, $state.Times[$_] }) -join ', '))
        if (-not $state.Started -and $Config.ShowStartupToast) {
            $next = Get-NextPrayer $state.Times $now
            $info = if ($next) { "Berikutnya {0} pukul {1:HH:mm}" -f $next.Name, $next.Time } else { 'Waktu shalat hari ini sudah lewat semua' }
            Show-Toast 'Pengingat Shalat aktif' $info
        }
        $state.Started = $true
    }

    if ($state.Times) {
        $before = [double]$Config.RemindBeforeMinutes
        foreach ($p in $Config.Prayers) {
            $t = $state.Times[$p]
            if (-not $t) { continue }

            $preKey = "$p-pre"
            if ($before -gt 0 -and -not $state.Fired[$preKey] -and $now -ge $t.AddMinutes(-$before)) {
                $state.Fired[$preKey] = $true
                if ($now -lt $t) {
                    $mins = [Math]::Ceiling(($t - $now).TotalMinutes)
                    Show-Toast ("{0} menit lagi {1}" -f $mins, $p) ("Pukul {0:HH:mm}. Siap-siap wudhu yuk~" -f $t) -Character $p
                }
            }

            if (-not $state.Fired[$p] -and $now -ge $t) {
                $state.Fired[$p] = $true
                if ($now -lt $t.AddMinutes($graceMinutes)) {
                    $title = if ($p -in 'Imsak', 'Terbit') { "Waktu $p - {0:HH:mm}" -f $t } else { "Waktunya shalat $p - {0:HH:mm}" -f $t }
                    Show-Toast $title (Get-Random -InputObject $CuteMessages) -Alarm -Character $p
                }
            }
        }
    }

    Start-Sleep -Seconds 20
}
