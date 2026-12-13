# Repo publik, detail internal di site.conf

Repo `opskit` sengaja dibuat publik agar mudah diunduh ke VM tanpa kredensial Git. Karena itu tidak ada detail internal yang di-commit: IP PRTG, regex naming convention, URL portal Acronis, sysLocation/sysContact, dan nilai sejenis dibaca dari `config/site.conf` (diabaikan git) atau ditanyakan saat runtime. Rahasia (token Acronis, passphrase SNMPv3, community SNMP) tidak pernah disimpan di site.conf, repo, log, maupun laporan. Rahasia hanya diminta lewat prompt tersembunyi dan langsung dibuang setelah dipakai.

## Consequences

- PR yang menambahkan IP, hostname, atau URL internal ke kode harus ditolak saat review.
- CI menolak pola bypass TLS (`curl -k`, `--insecure`, `--no-check-certificate`, `StrictHostKeyChecking=no/accept-new`).
