# Cloud Ops Toolkit

Library script yang dipakai tim cloud operations untuk mengelola VM Linux dan Windows milik Customer, mulai dari pengecekan setelah provisioning sampai penanganan insiden.

## Language

### Target

**VM**:
Satu mesin virtual milik Customer yang dikelola tim, baik Linux maupun Windows. Saat ini cakupannya hanya VM; layanan lain berada di luar cakupan.
_Avoid_: Server, host, node, box, instance

**Platform Family**:
Kelompok OS yang memiliki perilaku administrasi yang sama: `rhel`, `debian`, `suse`, `windows`.
_Avoid_: Distro, OS type

**Inventory**:
Daftar VM yang dikelola beserta pengelompokannya (Customer, env, Platform Family).
_Avoid_: Host list, server list, CMDB

### Layanan

**Customer**:
Pelanggan pemilik VM yang dilayani tim cloud operations.
_Avoid_: Client, tenant, user

**Work Order**:
Dokumen permintaan layanan yang menetapkan spesifikasi VM yang harus dipenuhi (OS, vCPU, memory, disk, jaringan, Service End-Date). Disingkat WO. Satu Work Order bisa mencakup lebih dari satu VM.
_Avoid_: Request, order, SO

**Service End-Date**:
Tanggal berakhirnya layanan VM milik Customer sesuai Work Order.
_Avoid_: Expiry, end date

**Handover**:
Saat kredensial VM diserahkan ke Customer. Handover menjadi batas antara Operations Checklist dan masa layanan berjalan.
_Avoid_: Delivery, serah terima

**Executor**:
Engineer cloud operations yang mengerjakan provisioning dan mengisi Operations Checklist.
_Avoid_: Operator, implementor

**Validator**:
Engineer cloud operations yang memeriksa ulang Operations Checklist yang dikerjakan Executor.
_Avoid_: Reviewer, approver, checker

**Evidence**:
Bukti hasil pengecekan suatu item Operations Checklist, yang dilampirkan ke platform operations checklist internal.
_Avoid_: Capture, screenshot, proof

### Akses

**Customer Credential**:
Akun awal yang dibuatkan untuk Customer dan diserahkan saat Handover.
_Avoid_: Customer user, initial account

**Maintenance Account**:
Akun milik tim yang tetap ada di VM setelah Handover untuk keperluan managed service. Akun ini bisa memiliki hak root/Administrator, bisa juga tidak.
_Avoid_: Ops user, service account

### Cara pakai

**Fleet Mode**:
Cara pakai di mana engineer menjalankan script dari Control Node terhadap banyak VM sekaligus, tanpa interaksi.
_Avoid_: Push mode, remote mode, batch mode

**Local Mode**:
Cara pakai di mana engineer menjalankan script langsung di satu VM secara interaktif, dipandu prompt.
_Avoid_: Pull mode, manual mode, wizard

**Control Node**:
Mesin tempat engineer menjalankan Fleet Mode, misalnya bastion atau jump host.
_Avoid_: Jump host, bastion, runner

### Aktivitas

**Operations Checklist**:
Serangkaian pengecekan wajib terhadap VM yang baru selesai di-provisioning, sebelum Handover. Checklist ini hanya memeriksa, tidak memperbaiki.
_Avoid_: Service Fulfillment Checklist, pre-activity, post-provisioning check, handover check

**Incident Log Bundle**:
Kumpulan log dan informasi diagnostik dari VM yang diambil untuk keperluan analisis suatu insiden.
_Avoid_: Log dump, support bundle

**Compliance Check**:
Pengecekan konfigurasi VM terhadap baseline hardening yang ditetapkan.
_Avoid_: Audit, hardening scan
