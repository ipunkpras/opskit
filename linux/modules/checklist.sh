# shellcheck shell=bash
# opskit — Operations Checklist (Linux).
# Memverifikasi VM baru sebelum Handover sesuai formulir Service Fulfillment
# Checklist. Hanya MEMERIKSA, tidak mengubah konfigurasi apa pun.

SEC_TV="Technical Verification"
SEC_MON="Monitoring Integration Readiness"
SEC_DOC="Delivery & Documentation Verification"

# Nilai Work Order (diisi Executor).
WO_HOSTNAME=""; WO_OS=""; WO_VCPU=""; WO_MEM=""; WO_DISKS=""
WO_IP=""; WO_GW=""; WO_ROUTES=""; WO_END_DATE=""
PRTG_IPS=""; NAME_REGEX=""; PING_LOCAL=""; PING_INET=""; PING_SCOPE=""

# Hapus nilai rahasia dari output konfigurasi SNMP sebelum masuk Evidence.
ck__snmp_redact() {
  sed -E \
    -e 's/^([[:space:]]*createUser[[:space:]]+[^[:space:]]+).*/\1 <disembunyikan>/I' \
    -e 's/^([[:space:]]*(rocommunity6?|rwcommunity6?)[[:space:]]+)[^[:space:]]+/\1<disembunyikan>/I' \
    -e 's/^([[:space:]]*com2sec6?[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+)[^[:space:]]+/\1<disembunyikan>/I'
}

ck__snmp_conf_dump() { grep -Ev '^[[:space:]]*(#|$)' "$1" | ck__snmp_redact; }

# Gabungan isi semua file konfigurasi snmpd.
ck__snmp_conf_cat() { local f; while IFS= read -r f; do cat "$f"; done < <(ck__snmp_conf_files); }

ck__snmp_conf_files() {
  local f
  for f in /etc/snmp/snmpd.conf /etc/snmp/snmpd.conf.d/*.conf; do [[ -f $f ]] && echo "$f"; done
}

# ------------------------------------------------------------------ TV-02 --
ck_spec() {
  local fail=0 pretty want got mem_kb disks_actual disks_wo
  pretty=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}")
  evidence_run 01-spesifikasi-vm "cat /etc/os-release" cat /etc/os-release
  evidence_run 01-spesifikasi-vm "hostnamectl" hostnamectl
  evidence_run 01-spesifikasi-vm "lscpu" lscpu
  evidence_run 01-spesifikasi-vm "free -h" free -h
  evidence_run 01-spesifikasi-vm "lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT" lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT
  evidence_run 01-spesifikasi-vm "df -hT -x tmpfs -x devtmpfs" df -hT -x tmpfs -x devtmpfs

  want=$(echo "$WO_OS" | tr '[:upper:]' '[:lower:]' | xargs)
  got=$(echo "$pretty" | tr '[:upper:]' '[:lower:]')
  if [[ $got == *"$want"* ]]; then ck_ok "OS: WO \"$WO_OS\" | aktual \"$pretty\""
  else ck_fail "OS: WO \"$WO_OS\" | aktual \"$pretty\""; fail=1; fi

  got=$(nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)
  if [[ $got == "$WO_VCPU" ]]; then ck_ok "vCPU: WO $WO_VCPU | aktual $got"
  else ck_fail "vCPU: WO $WO_VCPU | aktual $got"; fail=1; fi

  # MemTotal lebih kecil dari RAM fisik (dipakai kernel), toleransi 10%.
  mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
  got=$(awk -v k="$mem_kb" 'BEGIN { printf "%.1f", k / 1048576 }')
  if awk -v a="$got" -v w="$WO_MEM" 'BEGIN { d = a - w; if (d < 0) d = -d; exit !(d <= w * 0.10 + 0.25) }'; then
    ck_ok "Memory: WO ${WO_MEM} GB | aktual ${got} GiB (MemTotal)"
  else ck_fail "Memory: WO ${WO_MEM} GB | aktual ${got} GiB (MemTotal)"; fail=1; fi

  disks_actual=$(lsblk -dbno NAME,SIZE,TYPE 2>/dev/null | awk '$3 == "disk" && $1 !~ /^(fd|sr|zram|loop)/ { printf "%d\n", ($2 / 1073741824) + 0.5 }' | sort -n | paste -sd, -)
  disks_wo=$(echo "$WO_DISKS" | tr ',' '\n' | sort -n | paste -sd, -)
  if awk -v a="$disks_actual" -v w="$disks_wo" 'BEGIN {
        na = split(a, x, ","); nw = split(w, y, ",");
        if (na != nw) exit 1;
        for (i = 1; i <= na; i++) { d = x[i] - y[i]; if (d < 0) d = -d; if (d > 1) exit 1 }
        exit 0 }'; then
    ck_ok "Disk: WO ${disks_wo} GB ($(echo "$disks_wo" | tr ',' '\n' | wc -l) disk) | aktual ${disks_actual} GB"
  else
    ck_fail "Disk: WO ${disks_wo} GB ($(echo "$disks_wo" | tr ',' '\n' | wc -l) disk) | aktual ${disks_actual:-?} GB"; fail=1
  fi
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# ------------------------------------------------------------------ TV-03 --
ck_network() {
  local fail=0 r dest gw
  evidence_run 05-jaringan "ip -4 addr show" ip -4 addr show
  evidence_run 05-jaringan "ip -4 route show" ip -4 route show
  evidence_run 05-jaringan "cat /etc/resolv.conf" cat /etc/resolv.conf

  if ip -o -4 addr show 2>/dev/null | grep -qw "inet ${WO_IP}"; then ck_ok "IP & subnet: ${WO_IP} terpasang"
  else ck_fail "IP & subnet: ${WO_IP} tidak ditemukan ($(ip -o -4 addr show scope global | awk '{print $4}' | paste -sd' ' -))"; fail=1; fi

  if ip -4 route show default 2>/dev/null | grep -qw "via ${WO_GW}"; then ck_ok "Gateway: default via ${WO_GW}"
  else ck_fail "Gateway: WO ${WO_GW} | aktual $(ip -4 route show default | awk '{print $3}' | paste -sd' ' -)"; fail=1; fi

  if [[ -z ${WO_ROUTES// /} || $WO_ROUTES == "-" ]]; then
    ck_info "Static route: tidak ada di WO"
  else
    IFS=';' read -r -a _routes <<< "$WO_ROUTES"
    for r in "${_routes[@]}"; do
      r=$(echo "$r" | xargs)
      dest=${r%% via *}; gw=${r##* via }
      if ip -4 route show "$dest" 2>/dev/null | grep -qw "via $gw"; then ck_ok "Static route: $dest via $gw"
      else ck_fail "Static route: $dest via $gw tidak ditemukan"; fail=1; fi
    done
  fi
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# ------------------------------------------------------------------ TV-05 --
ck_ping() {
  local fail=0 t tr
  local -a targets=("$PING_LOCAL")
  [[ $PING_SCOPE == both ]] && targets+=("$PING_INET")
  for t in "${targets[@]}"; do
    if evidence_run 02-ping-inbound-outbound "ping -c 4 -W 2 $t" ping -c 4 -W 2 "$t"; then
      ck_ok "Ping outbound ke $t: $(echo "$EV_OUT" | grep -Eo '[0-9]+% packet loss' | head -n1)"
    else
      ck_fail "Ping outbound ke $t gagal"; fail=1
    fi
    if have traceroute; then trc=(traceroute -n -w 2 -q 1 -m 15 "$t")
    elif have tracepath; then trc=(tracepath -n -m 15 "$t")
    else trc=(); fi
    if [[ ${#trc[@]} -gt 0 ]]; then
      evidence_run 02-ping-inbound-outbound "${trc[*]}" timeout 60 "${trc[@]}"
      ck_info "Traceroute ke $t tercatat di Evidence"
    else
      ck_warn "traceroute/tracepath tidak terpasang; traceroute dilewati"
    fi
  done
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# Rekam ping inbound selama N detik (butuh tcpdump).
ck_ping_inbound_capture() {
  evidence_run 02-ping-inbound-outbound "tcpdump -n -i any -c 10 'icmp[icmptype] == icmp-echo' (maks 45 detik)" \
    timeout 45 tcpdump -n -l -i any -c 10 'icmp[icmptype] == icmp-echo'
  if echo "$EV_OUT" | grep -q 'ICMP echo request'; then
    ck_ok "Ping inbound terekam: $(echo "$EV_OUT" | grep -c 'ICMP echo request') paket echo request"
    ck_end PASS
  else
    ck_fail "Tidak ada ping inbound yang terekam dalam 45 detik"
    ck_end FAIL
  fi
}

# ----------------------------------------------------------------- MON-01 --
ck_snmp_service() {
  local fail=0 f
  if ! have snmpd; then ck_fail "snmpd tidak terpasang"; ck_end FAIL; return; fi
  evidence_run 06-snmp "systemctl status snmpd --no-pager -n 0" systemctl status snmpd --no-pager -n 0
  evidence_run 06-snmp "ss -lunp 'sport = :161'" ss -lunp 'sport = :161'
  while IFS= read -r f; do
    evidence_run 06-snmp "grep -Ev '^\s*(#|$)' $f (nilai rahasia disembunyikan)" ck__snmp_conf_dump "$f"
  done < <(ck__snmp_conf_files)
  if systemctl is-active --quiet snmpd; then ck_ok "Service snmpd aktif"; else ck_fail "Service snmpd tidak aktif"; fail=1; fi
  if systemctl is-enabled --quiet snmpd 2>/dev/null; then ck_ok "Service snmpd enabled saat boot"; else ck_fail "Service snmpd tidak enabled"; fail=1; fi
  if ss -lun 'sport = :161' 2>/dev/null | awk 'NR > 1 {print $4}' | grep -qvE '^(127\.|\[::1\])'; then
    ck_ok "snmpd mendengarkan UDP 161 di antarmuka non-loopback"
  else
    ck_fail "snmpd tidak mendengarkan UDP 161 di antarmuka jaringan (cek agentaddress)"; fail=1
  fi
  if ck__snmp_conf_cat 2>/dev/null | grep -Eqi '^[[:space:]]*rouser[[:space:]]'; then
    ck_ok "Akses SNMPv3 read-only (rouser) terkonfigurasi"
  else
    ck_fail "Tidak ada rouser SNMPv3 di konfigurasi"; fail=1
  fi
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# ----------------------------------------------------------------- MON-02 --
ck_snmp_acl() {
  local fw fail=0 ip zone rules
  fw=$(fw_backend)
  ck_info "Backend firewall: $fw"
  case $fw in
    firewalld)
      evidence_run 06-snmp "firewall-cmd --list-all-zones (zona aktif)" bash -c 'for z in $(firewall-cmd --get-active-zones | grep -v "^ "); do firewall-cmd --zone="$z" --list-all; done'
      for zone in $(firewall-cmd --get-active-zones 2>/dev/null | grep -v '^ '); do
        if firewall-cmd --zone="$zone" --list-services 2>/dev/null | grep -qw snmp; then
          ck_fail "Zona $zone membuka service snmp untuk semua IP"; fail=1
        fi
        if firewall-cmd --zone="$zone" --list-ports 2>/dev/null | grep -qw '161/udp'; then
          ck_fail "Zona $zone membuka port 161/udp untuk semua IP"; fail=1
        fi
        rules+=$(firewall-cmd --zone="$zone" --list-rich-rules 2>/dev/null)$'\n'
      done
      for ip in ${PRTG_IPS//,/ }; do
        if echo "$rules" | grep -F "source address=\"$ip" | grep -q 'port="161"'; then ck_ok "Rich rule UDP 161 dari PRTG $ip"
        else ck_fail "Tidak ada rich rule UDP 161 dari PRTG $ip"; fail=1; fi
      done ;;
    ufw)
      evidence_run 06-snmp "ufw status numbered" ufw status numbered
      if ufw status | grep -E '^161(/udp)?[[:space:]]' | grep -q 'Anywhere'; then
        ck_fail "ufw mengizinkan UDP 161 dari Anywhere"; fail=1
      fi
      for ip in ${PRTG_IPS//,/ }; do
        if ufw status | grep -E '^161(/udp)?[[:space:]]' | grep -qw "$ip"; then ck_ok "ufw mengizinkan UDP 161 dari PRTG $ip"
        else ck_fail "ufw tidak punya aturan UDP 161 dari PRTG $ip"; fail=1; fi
      done ;;
    nftables|iptables)
      if [[ $fw == nftables ]]; then evidence_run 06-snmp "nft list ruleset" nft list ruleset
      else evidence_run 06-snmp "iptables -S" iptables -S; fi
      for ip in ${PRTG_IPS//,/ }; do
        if echo "$EV_OUT" | grep -F "$ip" | grep -q '161'; then ck_ok "Aturan $fw untuk UDP 161 dari $ip ditemukan"
        else ck_fail "Tidak ada aturan $fw untuk UDP 161 dari $ip"; fail=1; fi
      done
      ck_warn "Aturan $fw dicek secara heuristik, mohon verifikasi Evidence" ;;
    none)
      ck_fail "Tidak ada firewall aktif: SNMP UDP 161 bisa diakses dari IP mana pun"; fail=1 ;;
  esac
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# ----------------------------------------------------------------- MON-03 --
ck_snmp_community() {
  local hits
  hits=$(ck__snmp_conf_cat 2>/dev/null | grep -Ei '^[[:space:]]*(rocommunity6?|rwcommunity6?|com2sec6?)[[:space:]]')
  if [[ -z $hits ]]; then
    ck_ok "Tidak ada konfigurasi community v1/v2c (standar SNMPv3)"
    ck_end PASS
  else
    echo "$hits" | grep -qiw public && ck_fail "Community \"public\" aktif"
    ck_fail "Ada $(echo "$hits" | wc -l) baris community v1/v2c, padahal standar SNMPv3"
    ck_end FAIL
  fi
}

# ----------------------------------------------------------------- MON-04 --
# Kredensial dikirim lewat file snmp.conf sementara (bukan argumen perintah).
ck_snmp_walk() {
  local dir=$1
  if ! have snmpwalk; then ck_fail "snmpwalk tidak terpasang (paket net-snmp-utils / snmp)"; ck_end FAIL; return; fi
  if evidence_run 06-snmp "snmpwalk -v3 authPriv 127.0.0.1 system (kredensial dari input, tidak dicatat)" \
       env SNMPCONFPATH="$dir" SNMP_PERSISTENT_DIR="$dir" timeout 20 snmpwalk -t 3 -r 1 127.0.0.1 1.3.6.1.2.1.1; then
    if echo "$EV_OUT" | grep -q -- '1\.1\.0\|sysDescr'; then
      ck_ok "snmpwalk v3 berhasil: $(echo "$EV_OUT" | head -n1 | cut -c1-90)"
      ck_end PASS; return
    fi
  fi
  ck_fail "snmpwalk v3 gagal: $(echo "$EV_OUT" | tail -n1 | cut -c1-120)"
  ck_end FAIL
}

# ----------------------------------------------------------------- DOC-01 --
ck_naming() {
  local fail=0 short
  short=$(hostname -s 2>/dev/null || hostname)
  if [[ ${short,,} == "${WO_HOSTNAME,,}" ]]; then ck_ok "Hostname: WO $WO_HOSTNAME | aktual $short"
  else ck_fail "Hostname: WO $WO_HOSTNAME | aktual $short"; fail=1; fi
  if [[ -n $NAME_REGEX ]]; then
    if [[ $short =~ $NAME_REGEX ]]; then ck_ok "Hostname sesuai naming convention ($NAME_REGEX)"
    else ck_fail "Hostname tidak sesuai naming convention ($NAME_REGEX)"; fail=1; fi
  else
    ck_warn "VM_NAME_REGEX belum diatur di site.conf; naming convention tidak dicek otomatis"
  fi
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# ----------------------------------------------------------------- DOC-02 --
ck_login() {
  local fail=0 port
  evidence_run 04-login-remote "systemctl status sshd --no-pager -n 0" bash -c 'systemctl status sshd --no-pager -n 0 2>/dev/null || systemctl status ssh --no-pager -n 0'
  evidence_run 04-login-remote "sshd -T (ringkas)" bash -c "sshd -T 2>/dev/null | grep -Ei '^(port|listenaddress|permitrootlogin|passwordauthentication|pubkeyauthentication) '"
  port=$(echo "$EV_OUT" | awk 'tolower($1) == "port" {print $2; exit}')
  port=${port:-22}
  evidence_run 04-login-remote "ss -ltnp 'sport = :$port'" ss -ltnp "sport = :$port"
  evidence_run 04-login-remote "last -n 10 -a" last -n 10 -a
  if systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet ssh 2>/dev/null; then ck_ok "Service SSH aktif"
  else ck_fail "Service SSH tidak aktif"; fail=1; fi
  if ss -ltn "sport = :$port" 2>/dev/null | awk "NR > 1" | grep -q .; then ck_ok "SSH mendengarkan TCP $port"
  else ck_fail "Tidak ada yang mendengarkan TCP $port"; fail=1; fi
  [[ $fail == 0 ]] && ck_end PASS || ck_end FAIL
}

# =========================================================== Alur interaktif
checklist__collect() {
  local d
  ui_info "Data tiket & Work Order. Nilai diketik sesuai WO, bukan disalin dari VM."
  ui_text d "Ticket Number" "" "mis. SRV-12345" v_required;                report_meta "Ticket Number" "$d"
  ui_text d "WO Number" "" "mis. WO.00/DTC/AAA/00/0000" v_required;         report_meta "WO Number" "$d"
  ui_text d "Customer Name" "" "" v_required;                               report_meta "Customer Name" "$d"
  ui_text d "Cloud Operations Executor" "$(core_real_user)" "" v_required;  report_meta "Cloud Operations Executor" "$d"
  report_meta "Service Fulfillment Date" "$(date +%F)"
  report_meta "Hostname" "$(hostname)"
  report_meta "Platform" "$OS_PRETTY ($OS_FAMILY)"

  ui_text WO_HOSTNAME "Hostname sesuai WO" "" "" v_required
  ui_text WO_OS "OS sesuai WO" "" "mis. Ubuntu 22.04 / Rocky Linux 9" v_required
  ui_text WO_VCPU "vCPU sesuai WO" "" "angka" v_int
  ui_text WO_MEM "Memory (GB) sesuai WO" "" "angka, mis. 8" v_number
  ui_text WO_DISKS "Ukuran disk (GB) sesuai WO" "" "urutan bebas, pisah koma, mis. 50,100" v_disk_list
  ui_text WO_IP "IP address/prefix sesuai WO" "" "mis. 10.10.10.5/24" v_ipv4_cidr
  ui_text WO_GW "Gateway sesuai WO" "" "mis. 10.10.10.1" v_ipv4
  ui_text WO_ROUTES "Static route sesuai WO (opsional)" "" "<tujuan/prefix> via <gw>; ... atau Enter jika tidak ada" v_routes
  ui_text WO_END_DATE "Service End-Date sesuai WO" "" "YYYY-MM-DD" v_date
  report_meta "OS (WO)" "$WO_OS"
  report_meta "Spesifikasi (WO)" "${WO_VCPU} vCPU / ${WO_MEM} GB RAM / disk ${WO_DISKS} GB"
  report_meta "Network (WO)" "${WO_IP} gw ${WO_GW}${WO_ROUTES:+ ; route: $WO_ROUTES}"
  report_meta "Service End-Date" "$WO_END_DATE"

  cfg_ask PRTG_IPS PRTG_IPS "IP publik PRTG" "pisah koma" v_ipv4_list
  NAME_REGEX=$(cfg_get VM_NAME_REGEX)
  ui_select PING_SCOPE "Uji koneksi ke mana?" both \
    "both|Lokal dan Internet" \
    "local|Lokal saja|VM tanpa akses internet"
  PING_LOCAL=$(cfg_get PING_LOCAL_TARGET "$WO_GW")
  ui_text PING_LOCAL "Target ping lokal" "$PING_LOCAL" "default: gateway" v_required
  if [[ $PING_SCOPE == both ]]; then
    ui_text PING_INET "Target ping internet" "$(cfg_get PING_INTERNET_TARGET 8.8.8.8)" "" v_required
  fi
}

checklist_main() {
  local ts dir walkdir user authp authk privp privk c
  ui_intro "Operations Checklist · Linux"
  checklist__collect

  ts=$(date +%Y%m%d-%H%M%S)
  dir="$(core_real_home)/opskit-reports/$(echo "${META[Ticket Number]}" | tr -c 'A-Za-z0-9._-' '_')_$(hostname -s)_$ts"
  report_init "$dir" || { ui_error "Gagal membuat direktori laporan $dir"; return 1; }
  audit "checklist start ticket=${META[Ticket Number]} wo=${META[WO Number]}"

  # ---- Technical Verification
  ui_step "${C_BOLD}${SEC_TV}${C_RESET}"
  ask_manual TV-01 "$SEC_TV" "VM sudah terprovisioning di Cluster dan Datacenter yang tepat" "Cek di portal IaaS / vCenter."
  run_check TV-02 "$SEC_TV" "Spesifikasi VM sesuai WO (OS, vCPU, Memory, Disk)" ck_spec
  run_check TV-03 "$SEC_TV" "Network IaaS sesuai WO (IP, Subnet, Gateway, Static Route)" ck_network
  ask_manual TV-04 "$SEC_TV" "Security Group pada portal DCloud sesuai WO (if any)"
  run_check TV-05 "$SEC_TV" "Uji koneksi ping & traceroute ke Lokal dan/atau Internet" ck_ping
  if have tcpdump && ui_confirm "Rekam ping inbound dari external sekarang? (ping VM ini dari luar dalam 45 detik)" y; then
    run_check TV-05-IN "$SEC_TV" "Uji koneksi: ping inbound dari external ke OS" ck_ping_inbound_capture
  else
    assist_confirm TV-05 "Ping inbound dari external ke VM berhasil?"
  fi
  ui_info "Service End-Date WO: ${WO_END_DATE}. Ambil capture-nya dari portal DCloud."
  ask_manual TV-06 "$SEC_TV" "Service End-Date sudah dikonfigurasi sesuai WO (${WO_END_DATE})"

  # ---- Monitoring Integration Readiness
  ui_step "${C_BOLD}${SEC_MON}${C_RESET}"
  run_check MON-01 "$SEC_MON" "Konfigurasi service SNMP pada OS VM" ck_snmp_service
  run_check MON-02 "$SEC_MON" "Allow SNMP read-only hanya dari IP Public PRTG" ck_snmp_acl
  run_check MON-03 "$SEC_MON" "Tidak ada community \"public\" / v1-v2c yang aktif" ck_snmp_community
  if ui_confirm "Jalankan uji SNMP walk v3 sekarang? (butuh kredensial SNMPv3)" y; then
    ui_text user "SNMPv3 username" "$(cfg_get SNMP_V3_USER)" "" v_required
    ui_select authp "Auth protocol" SHA "SHA|SHA" "SHA-256|SHA-256" "SHA-512|SHA-512" "MD5|MD5|tidak disarankan"
    ui_password authk "Auth passphrase" v_secret8
    ui_select privp "Privacy protocol" AES "AES|AES (128)" "AES-256|AES-256|butuh net-snmp dengan dukungan AES-256" "DES|DES|tidak disarankan"
    ui_password privk "Privacy passphrase" v_secret8
    walkdir=$(mktemp -d "$OPSKIT_TMP/snmp.XXXXXX")
    printf 'defVersion 3\ndefSecurityName %s\ndefSecurityLevel authPriv\ndefAuthType %s\ndefAuthPassphrase %s\ndefPrivType %s\ndefPrivPassphrase %s\n' \
      "$user" "$authp" "$authk" "$privp" "$privk" > "$walkdir/snmp.conf"
    authk=""; privk=""
    run_check MON-04 "$SEC_MON" "Uji SNMP walk/test (service SNMP berjalan)" ck_snmp_walk "$walkdir"
    rm -rf "$walkdir"
  else
    report_add MON-04 "$SEC_MON" "Uji SNMP walk/test (service SNMP berjalan)" PENDING MANUAL "Uji snmpwalk tidak dijalankan"
  fi

  # ---- Delivery & Documentation Verification
  ui_step "${C_BOLD}${SEC_DOC}${C_RESET}"
  run_check DOC-01 "$SEC_DOC" "Naming convention standar VM sesuai ketentuan internal" ck_naming
  run_check DOC-02 "$SEC_DOC" "Uji credential Portal/VM, login berhasil (Console Portal/SSH)" ck_login
  assist_confirm DOC-02 "Login dengan credential Customer via SSH & console portal berhasil?"
  ask_manual DOC-03 "$SEC_DOC" "Lampirkan Service Delivery Information Work Order pada tiket internal"
  ask_manual DOC-04 "$SEC_DOC" "Lampirkan share-link Operations Checklist pada tiket internal"
  ask_manual DOC-05 "$SEC_DOC" "Kirim informasi credential ke PIC Customer (direct-email / Requestor sesuai WO)"
  ask_manual DOC-06 "$SEC_DOC" "Perbarui customer record jika ada penambahan/perubahan data customer"

  report_finalize
  ui_step "Laporan & Evidence disusun"
  read -r -a c <<< "$(report__counts)"
  audit "checklist done ticket=${META[Ticket Number]} pass=${c[0]} fail=${c[1]} pending=${c[3]} skipped=${c[2]}"
  ui_note "Hasil Operations Checklist" \
    "PASS ${c[0]}  |  FAIL ${c[1]}  |  PENDING ${c[3]}  |  SKIPPED ${c[2]}" \
    "" \
    "Laporan : $dir/report.html" \
    "Ringkas : $dir/summary.txt" \
    "Evidence: $dir/evidence/" \
    "Arsip   : $dir.tar.gz"
  ui_info "Unduh arsip dari laptop Anda, mis.:
${C_DIM}scp $(core_real_user)@<ip-vm>:$dir.tar.gz .${C_RESET}"
  if (( c[1] > 0 )); then ui_outro "${C_YELLOW}Ada ${c[1]} item FAIL. Perbaiki lalu jalankan ulang checklist.${C_RESET}"
  else ui_outro "${C_GREEN}Checklist selesai.${C_RESET}"; fi
}
