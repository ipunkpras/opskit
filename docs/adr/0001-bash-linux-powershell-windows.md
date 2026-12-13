# Bash untuk Linux, PowerShell untuk Windows

Walaupun awalnya direncanakan sebagai "library bash", script untuk Windows ditulis dalam PowerShell. Alasannya, Bash tidak native di Windows Server dan tidak bisa mengakses WMI, registry, IIS, atau Windows Update dengan baik. Yang diseragamkan antar-OS adalah antarmukanya (nama perintah, flag, format output, exit code), bukan bahasanya.

## Considered Options

- Semua Bash, dengan WSL atau Cygwin di Windows: ditolak karena jarang terpasang di server dan akses ke subsistem Windows buruk.
- Semua PowerShell 7, karena juga jalan di Linux: ditolak karena pwsh tidak terpasang secara default di distro Linux.
