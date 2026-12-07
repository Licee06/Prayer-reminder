# Hentikan Pengingat Shalat dan hapus dari startup.
$lnkPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Pengingat Shalat.lnk'
if (Test-Path $lnkPath) { Remove-Item $lnkPath -Force; Write-Host 'Shortcut startup dihapus.' }
$menuLnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Pengingat Shalat.lnk'
if (Test-Path $menuLnk) { Remove-Item $menuLnk -Force; Write-Host 'Shortcut Start Menu dihapus.' }

Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
    Where-Object { $_.CommandLine -like '*ShalatReminder.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host "Proses $($_.ProcessId) dihentikan." }

Remove-Item 'HKCU:\Software\Classes\AppUserModelId\ShalatReminder' -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'Selesai. (Log & lokasi tersimpan ada di %LOCALAPPDATA%\ShalatReminder, hapus manual bila perlu.)'
