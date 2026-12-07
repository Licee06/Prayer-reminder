# Pengingat Shalat

Notifikasi waktu shalat di Windows yang menyesuaikan lokasi laptop. Hanya pakai PowerShell bawaan Windows, tanpa instal apa pun.

- **Lokasi**: Windows Location (WiFi/GPS), dicek ulang tiap 30 menit. Kalau pindah lebih dari 5 km, jadwal dihitung ulang dan muncul notifikasi. Cadangannya lokasi dari IP (ipwho.is / ipapi.co), lalu lokasi terakhir yang tersimpan.
- **Perhitungan**: metode Kemenag RI (Subuh 20°, Isya 18°, Ashar Syafi'i, ihtiyat 2 menit), dihitung di laptop sendiri, jadi tetap jalan tanpa internet.
- **Notifikasi**: pengingat 10 menit sebelum waktu shalat, lalu notifikasi saat masuk waktu yang tetap di layar sampai ditutup (ada tombol Tunda dan Tutup).

## Perintah

```powershell
.\install.ps1                                                    # pasang auto-start + jalankan
.\uninstall.ps1                                                  # hentikan + hapus dari startup
powershell -ExecutionPolicy Bypass -File .\ShalatReminder.ps1 -Show   # lihat jadwal hari ini
powershell -ExecutionPolicy Bypass -File .\ShalatReminder.ps1 -Test   # kirim notifikasi uji
```

**Monitor:** pop-up muncul di pojok kanan bawah monitor ke-2 kalau tersambung, kalau tidak di monitor 1 (`"PopupScreen": "secondary"`). Pilihan lain: `"primary"`, nama device seperti `"\\\\.\\DISPLAY1"`, atau `"toast"` untuk memakai notifikasi Windows biasa. Notifikasi Windows tetap dicatat di Notification Center, tapi tanpa pop-up di monitor utama.

**Karakter:** setiap pengingat menampilkan karakter chibi acak dari folder `karakter\`. Tambah atau hapus PNG di sana sesukanya; latar transparan paling rapi. Untuk karakter khusus per waktu shalat, beri nama file sesuai waktunya, misalnya `karakter\Maghrib.png`. Gambar karakter tidak ikut di repo ini (lihat `.gitignore`) karena fan art milik pembuatnya masing-masing. Isi folder `karakter\` dengan gambarmu sendiri; tanpa gambar, pop-up tetap jalan tanpa karakter.

Notifikasi dikirim atas nama "Windows PowerShell" dengan label "Pengingat Shalat", karena Windows belum tentu menampilkan notifikasi dari ID aplikasi baru. Setelah reboot, bisa dicoba `"UseCustomAppName": true` agar tampil atas nama "Pengingat Shalat". Kalau notifikasi jadi tidak muncul, kembalikan ke `false`.

Setelan ada di `config.json` (menit pengingat, daftar shalat, kunci lokasi manual, dll). Setelah mengubahnya, jalankan ulang dengan `uninstall.ps1` lalu `install.ps1`.
Log: `%LOCALAPPDATA%\ShalatReminder\log.txt`.
