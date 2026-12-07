# Pasang Pengingat Shalat agar otomatis jalan setiap login, lalu jalankan sekarang.
$ErrorActionPreference = 'Stop'
$vbs      = Join-Path $PSScriptRoot 'start-hidden.vbs'
$startup  = [Environment]::GetFolderPath('Startup')
$lnkPath  = Join-Path $startup 'Pengingat Shalat.lnk'

$sh  = New-Object -ComObject WScript.Shell
$lnk = $sh.CreateShortcut($lnkPath)
$lnk.TargetPath       = "$env:WINDIR\System32\wscript.exe"
$lnk.Arguments        = "`"$vbs`""
$lnk.WorkingDirectory = $PSScriptRoot
$lnk.Description      = 'Pengingat waktu shalat sesuai lokasi'
$lnk.Save()
Write-Host "Shortcut startup dibuat: $lnkPath"

Start-Process "$env:WINDIR\System32\wscript.exe" -ArgumentList "`"$vbs`""
Write-Host 'Pengingat Shalat dijalankan di latar.'
