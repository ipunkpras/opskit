---
status: accepted (ditunda untuk v0.1)
---

# Data ditulis dalam YAML, dikompilasi saat build

Data deklaratif seperti profil Operations Checklist, public key Maintenance Account, dan baseline ditulis dalam YAML di repo supaya mudah di-review lewat PR. Langkah build rilis mengompilasinya menjadi file `.sh` (variabel/array bash) dan `.psd1` (PowerShell data file). VM hanya menerima hasil kompilasi, karena Bash 4.2 dan PowerShell 5.1 di VM tidak bisa membaca YAML/JSON tanpa `jq`/`yq`, dan dependensi tambahan tidak bisa dijamin ada di VM Customer.

## Considered Options

- Membundel binary `jq`: ditolak karena menambah binary pihak ketiga ke VM Customer.
- Format flat `key=value`: ditolak karena tidak cukup ekspresif untuk profil checklist bertingkat.

## Consequences

- Mengedit YAML tanpa build tidak berpengaruh apa pun di VM.
- CI wajib memverifikasi bahwa hasil kompilasi sinkron dengan YAML.

## Status

Ditunda pada 2026-12-14. Di v0.1 (hanya mode interaktif) daftar item checklist masih ditulis langsung di modul Bash/PowerShell, dan nilai situs memakai `site.conf` (`KEY="nilai"`), yang bisa dibaca kedua bahasa tanpa dependensi. Langkah kompilasi YAML diterapkan ketika profil checklist mulai bervariasi per env/role, atau ketika Fleet Mode dibangun.
