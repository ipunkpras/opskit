# SNMPv3 untuk Linux, SNMPv2c untuk Windows

Standar monitoring PRTG adalah SNMPv3 authPriv. Namun layanan SNMP bawaan Windows Server hanya mendukung v1/v2c, sehingga VM Windows memakai SNMPv2c dengan pengamanan berikut: community bukan `public`, hak READ ONLY, dan `PermittedManagers` hanya berisi IP PRTG (plus `localhost` untuk uji lokal). Di Linux, pembatasan IP dilakukan lewat firewall, karena SNMPv3 di net-snmp tidak bisa membatasi IP sumber per user. Passphrase dibuat lewat `createUser` di persistent dir agar tersimpan sebagai localized key, bukan plaintext di `/etc/snmp/snmpd.conf`.

## Considered Options

- Agent SNMPv3 pihak ketiga di Windows: ditolak untuk v0.1 karena menambah software non-bawaan ke VM Customer.
- PRTG via WMI untuk Windows: tidak dipilih karena tim memakai SNMP untuk semua VM.
