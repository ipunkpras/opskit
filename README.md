# opskit

Toolkit interaktif untuk tim **cloud operations** yang mengelola VM Linux dan Windows milik Customer. Satu repo, dua bahasa native (**Bash** untuk Linux, **PowerShell** untuk Windows), dengan alur, istilah, dan bentuk laporan yang sama.

Tampilan prompt meniru gaya [Clack](https://github.com/bombshell-dev/clack) (dipakai oleh Vite/Astro). Semua prompt ditulis dalam Bash dan PowerShell murni, tanpa dependensi.

```
  opskit  v0.1.0  Toolkit Cloud Operations

┌  root@vm-app01 · Ubuntu 22.04.4 LTS (debian)
│
◆  Apa yang ingin dikerjakan?
│  ● Operations Checklist (verifikasi VM sebelum Handover)
│  ○ SNMPv3 setup
│  ○ Acronis agent
│  ○ Keluar
└
```

## Isi v0.1

| Modul | Linux (Bash ≥ 4.2) | Windows (PowerShell 5.1) |
|---|---|---|
| **Operations Checklist** | ✅ | ✅ |
| **SNMP setup** | SNMPv3 authPriv + firewall | SNMPv2c + PermittedManagers ([ADR-0005](docs/adr/0005-snmp-v3-linux-v2c-windows.md)) |
| **Acronis agent** | status / install / uninstall | status / install / uninstall |

**Operations Checklist** memverifikasi VM sebelum **Handover**, mengikuti formulir *Service Fulfillment Checklist*:
- **AUTO**: dicek oleh script, misalnya spesifikasi vs WO, IP/gateway/route, ping & traceroute, SNMP, hostname, dan SSH/RDP.
- **ASSISTED**: bukti dikumpulkan script, lalu Executor mengonfirmasi, misalnya ping inbound dan uji login.
- **MANUAL**: dikonfirmasi Executor, misalnya cluster/DC, Security Group, Service End-Date, dan lampiran tiket.

Checklist **hanya memeriksa**, tidak mengubah apa pun. Hasilnya:

```
~/opskit-reports/<ticket>_<hostname>_<waktu>/
├── report.html      laporan lengkap (status per item + Evidence)
├── summary.txt      ringkasan isian untuk platform operations checklist
├── results.json     data terstruktur (untuk integrasi Directus nanti)
└── evidence/        file Evidence per slot "Dokumentasi Validasi"
    ├── 01-spesifikasi-vm.txt
    ├── 02-ping-inbound-outbound.txt
    ├── 04-login-remote.txt
    ├── 05-jaringan.txt
    └── 06-snmp.txt
```

Semua hasil juga diarsipkan dalam `.tar.gz` (Linux) atau `.zip` (Windows), siap diunduh lalu diunggah ke platform.

## Cara pakai

### Linux

```bash
curl -fsSL https://github.com/ipunkpras/opskit/archive/refs/heads/main.tar.gz | tar xz
cd opskit-main
sudo bash linux/opskit            # menu utama
sudo bash linux/opskit checklist  # langsung ke modul
```

### Windows (PowerShell sebagai Administrator)

```powershell
Invoke-WebRequest https://github.com/ipunkpras/opskit/archive/refs/heads/main.zip -OutFile opskit.zip -UseBasicParsing
Expand-Archive opskit.zip -DestinationPath . ; cd opskit-main
Get-ChildItem -Recurse | Unblock-File
powershell -ExecutionPolicy Bypass -File .\windows\opskit.ps1
```

Tombol: `↑/↓` atau `j/k` untuk memilih, `Enter` untuk konfirmasi, `y/n` pada pertanyaan ya/tidak, dan `Ctrl+C` untuk batal.

Terminal tanpa Unicode (mis. console VGA portal): `OPSKIT_GLYPHS=ascii sudo -E bash linux/opskit`, atau `$env:OPSKIT_GLYPHS='ascii'` di Windows.

## Konfigurasi situs

Repo ini **publik**, jadi detail internal tidak di-commit ([ADR-0004](docs/adr/0004-public-repo-site-config.md)). Salin `config/site.conf.example` menjadi `config/site.conf`, lalu isi:
- `PRTG_IPS`
- `VM_NAME_REGEX`
- `ACRONIS_DOWNLOAD_BASE`
- `SNMP_SYSLOCATION` / `SNMP_SYSCONTACT`
- dan nilai lain yang tercantum di file contoh

Nilai yang kosong akan ditanyakan saat runtime, dan bisa disimpan untuk pemakaian berikutnya.

Lokasi site.conf dicari dengan urutan berikut:
1. `$OPSKIT_CONFIG`
2. `config/site.conf`
3. `/etc/opskit/site.conf`, atau `%ProgramData%\opskit\site.conf` di Windows

## Prinsip keamanan

- **Rahasia tidak pernah disimpan** di repo, site.conf, log, maupun laporan. Ini berlaku untuk token Acronis, passphrase SNMPv3, dan community SNMP. Semuanya diminta lewat prompt tersembunyi.
- Token Acronis di Linux dikirim lewat `--options-file` (mode 600) yang langsung di-*shred*, lalu dihapus dari log vendor.
- Passphrase SNMPv3 disimpan snmpd sebagai *localized key*, bukan plaintext di `snmpd.conf`. Uji `snmpwalk` membaca kredensial dari file konfigurasi sementara, bukan dari argumen perintah.
- Evidence SNMP menyembunyikan community dan `createUser`.
- **TLS selalu diverifikasi.** CI menolak `curl -k`, `--no-check-certificate`, dan pola sejenis.
- Installer Acronis di Windows wajib lolos verifikasi Authenticode dengan penerbit Acronis.
- Audit log (tanpa rahasia) ditulis ke `/var/log/opskit.log` atau `%ProgramData%\opskit\opskit.log`.

## Struktur repo

```
opskit/
├── linux/
│   ├── opskit                 entry point Bash
│   ├── lib/                   ui.sh (prompt Clack), core.sh, config.sh, platform.sh, report.sh
│   └── modules/               checklist.sh, snmp.sh, acronis.sh
├── windows/
│   ├── opskit.ps1             entry point PowerShell
│   ├── lib/                   UI.ps1, Core.ps1, Report.ps1
│   └── modules/               Checklist.ps1, Snmp.ps1, Acronis.ps1
├── config/site.conf.example
├── tests/                     smoke.sh, smoke.ps1
├── docs/adr/                  keputusan arsitektur
└── GLOSSARY.md                istilah domain (VM, Work Order, Handover, Evidence, ...)
```

### Menambah check baru

**Linux:** tulis fungsi `ck_xxx` di modul. Simpan bukti dengan `evidence_run <slot> "<label>" <perintah>`, laporkan hasil dengan `ck_ok`, `ck_fail`, `ck_warn`, atau `ck_info`, lalu tutup dengan `ck_end PASS|FAIL`. Daftarkan dengan:

```bash
run_check ID "Section" "Label" ck_xxx
```

**Windows:** tulis fungsi `Test-CkXxx` dan laporkan hasil dengan `Ck-Ok`, `Ck-Fail`, `Ck-Warn`, atau `Ck-Info`. Daftarkan dengan:

```powershell
Invoke-OpsCheck 'ID' 'Section' 'Label' { Test-CkXxx }
```

Aturan kontribusi:
- File `.ps1` **wajib ASCII**, karena PowerShell 5.1 membaca file tanpa BOM sebagai ANSI.
- Script Bash wajib kompatibel dengan **bash 4.2**: tanpa indeks array negatif, tanpa `declare -n`, dan tanpa `${var@Q}`.

### Test

```bash
bash tests/smoke.sh
```

```powershell
powershell -ExecutionPolicy Bypass -File tests\smoke.ps1
```

CI (`.github/workflows/ci.yml`) menjalankan:
- ShellCheck
- cek sintaks dan smoke test di **bash 4.2**
- larangan bypass TLS
- parse dan cek ASCII di **PowerShell 5.1**
- PSScriptAnalyzer
- smoke test Windows

## Roadmap

- **Fleet Mode**: eksekusi non-interaktif ke banyak VM lewat Ansible ([ADR-0002](docs/adr/0002-ansible-as-fleet-transport.md), ditunda).
- **Submit ke Directus**: kirim `results.json` dan file Evidence ke platform operations checklist lewat API.
- Manajemen akses: Customer Credential dan Maintenance Account.
- Incident Log Bundle dan Compliance Check.

## Asal-usul

Modul Acronis Linux adalah penulisan ulang dari [ipunkpras/acronis-installer](https://github.com/ipunkpras/acronis-installer) v2.13.0. Perubahannya:
- idempoten
- kompatibel dengan bash 4.2
- token tidak pernah tampil di layar
- TLS selalu diverifikasi

Diagnostik CVT/NIC dari script lama belum dipindahkan ke v0.1.
