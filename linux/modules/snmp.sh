# shellcheck shell=bash
# opskit — setup SNMPv3 (Linux) untuk integrasi monitoring PRTG.
#
# - Hanya SNMPv3 authPriv, tanpa community v1/v2c.
# - Passphrase TIDAK ditulis ke /etc/snmp/snmpd.conf. User dibuat lewat baris
#   createUser di persistent dir saat snmpd berhenti; snmpd mengubahnya
#   menjadi localized key (usmUser) dan menghapus baris aslinya saat start.
# - Pembatasan IP PRTG dilakukan lewat firewall (SNMPv3 di net-snmp tidak bisa
#   membatasi IP sumber per user).

snmp__persist_dir() {
  case $OS_FAMILY in
    debian) echo /var/lib/snmp ;;
    *) echo /var/lib/net-snmp ;;
  esac
}

snmp__packages() {
  case $OS_FAMILY in
    rhel) echo "net-snmp net-snmp-utils" ;;
    debian) echo "snmpd snmp" ;;
    suse) echo "net-snmp" ;;
  esac
}

snmp__install() {
  local p missing=()
  for p in $(snmp__packages); do pkg_installed "$p" || missing+=("$p"); done
  [[ ${#missing[@]} -eq 0 ]] && { echo "Paket sudah terpasang"; return 0; }
  # shellcheck disable=SC2068
  pkg_install ${missing[@]}
}

snmp__write_conf() {
  local conf=/etc/snmp/snmpd.conf user=$1 loc=$2 contact=$3
  mkdir -p /etc/snmp
  [[ -f $conf ]] && cp -p "$conf" "$conf.bak.$(date +%Y%m%d-%H%M%S)"
  umask 022
  cat > "$conf" <<EOF
# Dikelola oleh opskit v$OPSKIT_VERSION pada $(date '+%F %T %Z').
# Standar: SNMPv3 authPriv saja. Pembatasan IP PRTG via firewall.
agentaddress udp:161
sysLocation $loc
sysContact $contact
sysServices 72
rouser $user priv
EOF
  umask 077
}

# snmp__create_user USER AUTHP AUTHK PRIVP PRIVK  (dipanggil saat snmpd berhenti)
snmp__create_user() {
  local dir f owner
  dir=$(snmp__persist_dir); f=$dir/snmpd.conf
  mkdir -p "$dir"
  owner=$(stat -c '%U:%G' "$dir")
  [[ -f $f ]] || : > "$f"
  printf 'createUser %s %s "%s" %s "%s"\n' "$1" "$2" "$3" "$4" "$5" >> "$f"
  chown "$owner" "$f"; chmod 600 "$f"
}

snmp__usm_count() {
  local f; f=$(snmp__persist_dir)/snmpd.conf
  if [[ -f $f ]]; then grep -c '^usmUser' "$f"; else echo 0; fi
}

snmp__reset_users() {
  local f; f=$(snmp__persist_dir)/snmpd.conf
  [[ -f $f ]] || return 0
  cp -p "$f" "$f.bak.$(date +%Y%m%d-%H%M%S)"
  sed -i -e '/^usmUser/d' -e '/^createUser/d' "$f"
}

snmp__firewall() {
  local fw=$1 ip zone
  case $fw in
    firewalld)
      zone=$(firewall-cmd --get-default-zone)
      firewall-cmd --permanent --zone="$zone" --remove-service=snmp >/dev/null 2>&1
      firewall-cmd --permanent --zone="$zone" --remove-port=161/udp >/dev/null 2>&1
      for ip in ${PRTG_IPS//,/ }; do
        firewall-cmd --permanent --zone="$zone" --add-rich-rule="rule family=\"ipv4\" source address=\"$ip/32\" port port=\"161\" protocol=\"udp\" accept" || return 1
      done
      firewall-cmd --reload ;;
    ufw)
      for ip in ${PRTG_IPS//,/ }; do
        ufw allow from "$ip" to any port 161 proto udp comment 'opskit snmp prtg' || return 1
      done ;;
    *) return 1 ;;
  esac
}

snmp__selftest() {
  local dir=$1
  env SNMPCONFPATH="$dir" SNMP_PERSISTENT_DIR="$dir" timeout 20 snmpwalk -t 3 -r 1 127.0.0.1 1.3.6.1.2.1.1
}

snmp_main() {
  local user authp authk authk2 privp privk privk2 loc contact fw n dir
  ui_intro "SNMPv3 setup · Linux ($OS_PRETTY)"
  if [[ $OS_FAMILY == unknown ]]; then ui_error "Platform Family tidak dikenal; setup dibatalkan."; return 1; fi

  ui_info "Kredensial SNMPv3 hanya dipakai saat ini dan tidak disimpan oleh opskit."
  ui_text user "SNMPv3 username" "$(cfg_get SNMP_V3_USER)" "" v_required
  ui_select authp "Auth protocol" SHA "SHA|SHA" "SHA-256|SHA-256|butuh net-snmp >= 5.8" "SHA-512|SHA-512|butuh net-snmp >= 5.8"
  while true; do
    ui_password authk "Auth passphrase (min. 8 karakter)" v_secret8
    ui_password authk2 "Ulangi auth passphrase" v_secret_required
    [[ $authk == "$authk2" ]] && break
    ui_warn "Passphrase tidak sama, ulangi."
  done
  ui_select privp "Privacy protocol" AES "AES|AES (128)" "AES-256|AES-256|butuh net-snmp dengan dukungan AES-256"
  while true; do
    ui_password privk "Privacy passphrase (min. 8 karakter)" v_secret8
    ui_password privk2 "Ulangi privacy passphrase" v_secret_required
    [[ $privk == "$privk2" ]] && break
    ui_warn "Passphrase tidak sama, ulangi."
  done
  authk2=""; privk2=""
  cfg_ask PRTG_IPS PRTG_IPS "IP publik PRTG" "pisah koma" v_ipv4_list
  cfg_ask loc SNMP_SYSLOCATION "sysLocation" "mis. Datacenter A, Jakarta" v_required
  cfg_ask contact SNMP_SYSCONTACT "sysContact" "mis. tim-noc@perusahaan" v_required

  fw=$(fw_backend)
  n=$(snmp__usm_count)
  ui_note "Rencana perubahan" \
    "1. Pasang paket: $(snmp__packages)" \
    "2. Tulis ulang /etc/snmp/snmpd.conf (backup .bak.<waktu>)" \
    "3. Buat user SNMPv3 '$user' ($authp/$privp, authPriv)" \
    "4. Firewall ($fw): izinkan UDP 161 hanya dari $PRTG_IPS" \
    "5. Enable & restart snmpd, lalu uji snmpwalk lokal"
  ui_confirm "Lanjutkan?" y || { ui_outro "Dibatalkan, tidak ada perubahan."; return 0; }
  audit "snmp setup start user=$user prtg=$PRTG_IPS fw=$fw"

  ui_spin "Memasang paket SNMP" snmp__install || { ui_error "Gagal memasang paket:
$(tail -n 5 "$UI_SPIN_LOG")"; return 1; }

  if [[ $n -gt 0 ]]; then
    ui_warn "Sudah ada $n user SNMPv3 (usmUser) di $(snmp__persist_dir)/snmpd.conf."
    if ui_confirm "Hapus semua user SNMPv3 lama? (disarankan agar hanya user standar yang aktif)" y; then
      systemctl stop snmpd; snmp__reset_users
      ui_step "User SNMPv3 lama dihapus (backup dibuat)"
    fi
  fi

  ui_spin "Menghentikan snmpd" systemctl stop snmpd
  snmp__write_conf "$user" "$loc" "$contact"
  ui_step "/etc/snmp/snmpd.conf ditulis ulang"
  snmp__create_user "$user" "$authp" "$authk" "$privp" "$privk"
  ui_step "User SNMPv3 '$user' disiapkan"

  if [[ $fw == firewalld || $fw == ufw ]]; then
    ui_spin "Menerapkan aturan firewall ($fw)" snmp__firewall "$fw" || ui_warn "Gagal menerapkan firewall:
$(tail -n 3 "$UI_SPIN_LOG")"
  else
    ui_warn "Firewall aktif: $fw. opskit hanya mengatur firewalld/ufw.
Batasi UDP 161 hanya untuk $PRTG_IPS secara manual.
Firewall tidak diaktifkan otomatis karena berisiko memutus akses SSH."
  fi

  ui_spin "Enable & start snmpd" bash -c 'systemctl enable snmpd >/dev/null 2>&1; systemctl restart snmpd' \
    || { ui_error "snmpd gagal start:
$(journalctl -u snmpd -n 5 --no-pager 2>/dev/null)"; return 1; }
  sleep 2
  if grep -q "^createUser $user " "$(snmp__persist_dir)/snmpd.conf" 2>/dev/null; then
    ui_warn "Baris createUser belum dikonversi oleh snmpd. Cek: journalctl -u snmpd"
  else
    ui_step "Passphrase tersimpan sebagai localized key (bukan plaintext)"
  fi

  dir=$(mktemp -d "$OPSKIT_TMP/snmp.XXXXXX")
  printf 'defVersion 3\ndefSecurityName %s\ndefSecurityLevel authPriv\ndefAuthType %s\ndefAuthPassphrase %s\ndefPrivType %s\ndefPrivPassphrase %s\n' \
    "$user" "$authp" "$authk" "$privp" "$privk" > "$dir/snmp.conf"
  authk=""; privk=""
  if ui_spin "Uji snmpwalk v3 ke 127.0.0.1" snmp__selftest "$dir"; then
    ui_line "${C_DIM}$(head -n 1 "$UI_SPIN_LOG" | cut -c1-100)${C_RESET}"
    audit "snmp setup done user=$user selftest=ok"
    rm -rf "$dir"
    ui_outro "${C_GREEN}SNMPv3 siap. Jalankan Operations Checklist untuk verifikasi.${C_RESET}"
  else
    ui_error "snmpwalk gagal:
$(tail -n 3 "$UI_SPIN_LOG")"
    audit "snmp setup done user=$user selftest=fail"
    rm -rf "$dir"
    ui_outro "${C_YELLOW}Setup selesai, tetapi uji lokal gagal. Periksa journalctl -u snmpd.${C_RESET}"
  fi
}
