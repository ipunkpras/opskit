---
status: proposed (ditunda)
---

# Ansible hanya sebagai pengirim di Fleet Mode

Logika operasional tinggal di script, sehingga script tetap bisa dijalankan sendiri di satu VM dalam Local Mode. Ansible (ad-hoc atau playbook tipis) hanya bertugas mengirim dan menjalankan script ke banyak VM dalam Fleet Mode. Dengan begitu kita tidak perlu membangun sendiri paralelisme, retry, koneksi SSH/WinRM, dan Inventory, sementara logikanya tidak terkunci di dalam Ansible roles.

## Considered Options

- Runner paralel buatan sendiri (ssh + xargs/parallel): ditolak karena WinRM, retry, dan Inventory harus dibangun ulang.
- Murni Ansible roles: ditolak karena logika tidak bisa dipakai di VM yang tidak terjangkau dari Control Node.

## Status

Ditunda pada 2026-12-14. Fase 1 hanya membangun Local Mode (interaktif), karena tim belum memiliki environment automation dan tidak ada Control Node yang dapat menjangkau semua VM. Script tetap dirancang dengan logika yang terpisah dari prompt, supaya Fleet Mode bisa ditambahkan nanti tanpa menulis ulang logikanya.
