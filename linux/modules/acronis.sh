# shellcheck shell=bash
# opskit — Acronis Cyber Protect agent (Linux).
# Ditulis ulang dari ipunkpras/acronis-installer v2.13.0:
#  - idempoten: cek agent terpasang sebelum install, installer di-cache
#  - token diminta tersembunyi, dikirim lewat --options-file (mode 600) lalu
#    di-shred, dan dihapus dari log vendor
#  - TLS selalu diverifikasi (tidak pernah melewati validasi sertifikat)
#  - kompatibel bash 4.2 (RHEL/CentOS 7)

ACR_WORKDIR=${OPSKIT_WORKDIR:-/var/tmp/opskit}/acronis
ACR_UNINSTALLER=/usr/lib/Acronis/BackupAndRecovery/uninstall/uninstall
ACR_SERVICES=(aakore acronis_mms acronis_schedule acronis_kmod_service)
declare -A ACR_SVC_DESC=(
  [aakore]="Agent Core"
  [acronis_mms]="Managed Machine Service"
  [acronis_schedule]="Schedule Service"
  [acronis_kmod_service]="Kernel Module Service (one-shot)"
)

acr__curl() {
  local ca; ca=$(cfg_get ACRONIS_CA_BUNDLE)
  curl -fsSL --retry 2 --connect-timeout 15 ${ca:+--cacert "$ca"} "$@"
}

acr__installed() { svc_exists acronis_mms || [[ -x $ACR_UNINSTALLER ]]; }

acr__version() {
  local f=/opt/acronis/var/aakore/installer.version maj min pat build
  [[ -r $f ]] || { echo "-"; return; }
  maj=$(sed -n 's/^MAJOR_VERSION=//p' "$f"); min=$(sed -n 's/^MINOR_VERSION=//p' "$f")
  pat=$(sed -n 's/^PATCH_VERSION=//p' "$f"); build=$(sed -n 's/^BUILD_NUMBER=//p' "$f")
  echo "${maj:-?}.${min:-?}.${pat:-?}.${build:-?}"
}

acr__status_note() {
  local s st lines=()
  for s in "${ACR_SERVICES[@]}"; do
    if systemctl is-active --quiet "$s" 2>/dev/null; then st="active"
    elif svc_exists "$s"; then st="inactive"
    else st="tidak ada"; fi
    lines+=("$(printf '%-22s %-34s %s' "$s" "${ACR_SVC_DESC[$s]}" "$st")")
  done
  lines+=("" "Versi agent  : $(acr__version)")
  if lsmod 2>/dev/null | grep -q '^snapapi'; then lines+=("Modul snapapi: loaded")
  else lines+=("Modul snapapi: tidak loaded"); fi
  ui_note "Status Acronis agent" "${lines[@]}"
}

# Status download untuk spinner: "<terunduh> / <total>"
ACR_DL_EXPECTED=0
ACR_DL_TMP=""
acr__dl_status() {
  local got; got=$(stat -c%s "$ACR_DL_TMP" 2>/dev/null || echo 0)
  if (( ACR_DL_EXPECTED > 0 )); then
    printf '%d%% · %s / %s' "$(( got * 100 / ACR_DL_EXPECTED ))" "$(numfmt --to=iec "$got" 2>/dev/null || echo "$got")" "$(numfmt --to=iec "$ACR_DL_EXPECTED" 2>/dev/null || echo "$ACR_DL_EXPECTED")"
  else
    numfmt --to=iec "$got" 2>/dev/null || echo "$got"
  fi
}

acr__download() {
  local url=$1 dest=$2 got
  acr__curl -o "$dest.tmp" "$url" || { rm -f "$dest.tmp"; return 1; }
  got=$(stat -c%s "$dest.tmp")
  if (( ACR_DL_EXPECTED > 0 && got != ACR_DL_EXPECTED )); then
    echo "Ukuran tidak cocok: $got != $ACR_DL_EXPECTED"; rm -f "$dest.tmp"; return 1
  fi
  mv -f "$dest.tmp" "$dest" && chmod 700 "$dest"
}

acr__content_length() {
  acr__curl -I "$1" 2>/dev/null | awk 'tolower($1) ~ /^content-length:/ {v = $2} END {print int(v)}' | tr -d '\r'
}

# Status installer untuk spinner: baris terakhir log vendor.
ACR_INSTALL_LOG=""
acr__install_status() { tail -n 1 "$ACR_INSTALL_LOG" 2>/dev/null | tr -d '\r' | cut -c1-60; }

acr__run_installer() {
  local bin=$1 optfile=$2 tmpdir=$3 comp=$4
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
  if [[ -n $comp ]]; then
    "$bin" -a --options-file="$optfile" --tmp-dir="$tmpdir" --id="$comp" >> "$ACR_INSTALL_LOG" 2>&1
  else
    "$bin" -a --options-file="$optfile" --tmp-dir="$tmpdir" >> "$ACR_INSTALL_LOG" 2>&1
  fi
}

acr__wait_mms() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    systemctl is-active --quiet acronis_mms && return 0
    sleep 5
  done
  return 1
}

acronis_install() {
  local base rain page arch pattern ver installer url bin token comp optfile rc dl_free c
  local -a vers=() bins=() matches=() comps=() opts=()

  if acr__installed; then
    acr__status_note
    ui_confirm "Agent sudah terpasang. Install ulang?" n || { ui_outro "Tidak ada perubahan."; return 0; }
  fi

  cfg_ask base ACRONIS_DOWNLOAD_BASE "URL download portal Acronis" "mis. https://portal.example.com/download/u/baas/4.0" v_required
  base=${base%/}
  rain=$(cfg_get ACRONIS_REG_ADDRESS)

  ui_spin "Mengambil daftar versi dari portal" acr__curl "$base/" || { ui_error "Portal tidak bisa diakses: $base
$(tail -n 2 "$UI_SPIN_LOG")"; return 1; }
  page=$(cat "$UI_SPIN_LOG")
  mapfile -t vers < <(grep -oE 'href="[0-9]+\.[0-9]+\.[0-9]+/' <<< "$page" | sed -E 's/^href="//; s#/$##' | sort -uV)
  [[ ${#vers[@]} -eq 0 ]] && { ui_error "Tidak ada versi ditemukan di $base"; return 1; }
  for ver in "${vers[@]}"; do opts=("$ver|$ver" "${opts[@]}"); done
  opts[0]="${opts[0]}|terbaru"
  ui_select ver "Versi agent" "${vers[${#vers[@]}-1]}" "${opts[@]}"

  ui_spin "Memindai file installer" acr__curl "$base/$ver/" || { ui_error "Gagal membaca $base/$ver/"; return 1; }
  mapfile -t bins < <(grep -oE 'href="[^"]+\.bin"' "$UI_SPIN_LOG" | sed -E 's/^href="//; s/"$//' | sort -u)
  arch=$(uname -m)
  case $arch in
    x86_64|amd64) pattern='ForLinux_x86_64\.bin$' ;;
    i[3-6]86|x86) pattern='ForLinux_x86\.bin$' ;;
    aarch64|arm64) pattern='ForLinux_arm64?\.bin$' ;;
    *) pattern='ForLinux' ;;
  esac
  mapfile -t matches < <(printf '%s\n' "${bins[@]}" | grep -iE "$pattern")
  if [[ ${#matches[@]} -eq 1 ]]; then
    installer=${matches[0]}
    ui_step "Installer untuk $arch: $installer"
  else
    [[ ${#matches[@]} -eq 0 ]] && matches=("${bins[@]}")
    [[ ${#matches[@]} -eq 0 ]] && { ui_error "Tidak ada installer .bin di $base/$ver/"; return 1; }
    opts=(); for installer in "${matches[@]}"; do opts+=("$installer|$installer"); done
    ui_select installer "Pilih installer ($arch)" "${matches[0]}" "${opts[@]}"
  fi

  ui_info "Token registrasi dibuat di console portal Acronis (Add device → Registration token)."
  ui_password token "Registration token" v_secret_required

  mkdir -p "$ACR_WORKDIR"; chmod 700 "$ACR_WORKDIR"
  dl_free=$(df -Pk "$ACR_WORKDIR" | awk 'NR == 2 {print int($4 / 1048576)}')
  if (( dl_free < 3 )); then
    ui_warn "Ruang kosong di $ACR_WORKDIR hanya ${dl_free} GB (disarankan >= 3 GB)."
    ui_confirm "Tetap lanjut?" n || { token=""; return 1; }
  fi

  url="$base/$ver/$installer"
  bin="$ACR_WORKDIR/$installer"
  ACR_DL_EXPECTED=$(acr__content_length "$url"); ACR_DL_EXPECTED=${ACR_DL_EXPECTED:-0}
  if [[ -f $bin && $ACR_DL_EXPECTED -gt 0 && $(stat -c%s "$bin") -eq $ACR_DL_EXPECTED ]]; then
    ui_step "Installer sudah ada di cache, download dilewati"
  else
    ACR_DL_TMP="$bin.tmp"
    UI_SPIN_STATUS=acr__dl_status ui_spin "Mengunduh $installer" acr__download "$url" "$bin" \
      || { ui_error "Download gagal: $(tail -n 1 "$UI_SPIN_LOG")"; token=""; return 1; }
  fi

  mapfile -t comps < <("$bin" --components-list 2>/dev/null | grep -viE 'trueimage|permission denied')
  comp=""
  if [[ ${#comps[@]} -gt 0 ]]; then
    opts=("|Standard agent|disarankan")
    for c in "${comps[@]}"; do opts+=("$c|$c"); done
    ui_select comp "Komponen yang dipasang" "" "${opts[@]}"
  fi

  ui_note "Rencana instalasi" \
    "Installer : $installer (v$ver)" \
    "Komponen  : ${comp:-Standard agent}" \
    "Registrasi: ${rain:-server bawaan installer}" \
    "Log       : $ACR_WORKDIR/install-$(date +%F).log"
  ui_confirm "Mulai instalasi? (fase APT/DNF bisa 10-30 menit)" y || { token=""; ui_outro "Dibatalkan."; return 0; }
  audit "acronis install start ver=$ver installer=$installer comp=${comp:-standard}"

  optfile="$ACR_WORKDIR/.options"
  ( umask 077
    printf -- '--token=%s\n' "$token" > "$optfile"
    [[ -n $rain ]] && printf -- '--rain=%s\n' "$rain" >> "$optfile" )
  mkdir -p "$ACR_WORKDIR/installer-tmp"
  ACR_INSTALL_LOG="$ACR_WORKDIR/install-$(date +%F).log"
  printf '\n===== %s opskit install %s =====\n' "$(date '+%F %T')" "$installer" >> "$ACR_INSTALL_LOG"

  UI_SPIN_STATUS=acr__install_status ui_spin "Menginstal Acronis agent" acr__run_installer "$bin" "$optfile" "$ACR_WORKDIR/installer-tmp" "$comp"
  rc=$?
  if have shred; then shred -u "$optfile" 2>/dev/null; else rm -f "$optfile"; fi
  # pastikan token tidak tertinggal di log vendor
  T="$token" awk '{ t = ENVIRON["T"]; if (t != "") while ((i = index($0, t)) > 0) $0 = substr($0, 1, i - 1) "<token>" substr($0, i + length(t)); print }' \
    "$ACR_INSTALL_LOG" > "$ACR_INSTALL_LOG.tmp" && mv -f "$ACR_INSTALL_LOG.tmp" "$ACR_INSTALL_LOG"
  token=""

  if [[ $rc -ne 0 ]]; then
    audit "acronis install fail rc=$rc"
    ui_error "Installer gagal (exit $rc). 5 baris terakhir log:
$(tail -n 5 "$ACR_INSTALL_LOG")"
    ui_outro "${C_RED}Instalasi gagal.${C_RESET} Log: $ACR_INSTALL_LOG"
    return "$rc"
  fi

  if ui_spin "Menunggu acronis_mms aktif" acr__wait_mms; then
    audit "acronis install ok"
  else
    ui_warn "acronis_mms belum aktif. Modul kernel mungkin butuh reboot. Cek: systemctl status acronis_mms"
    audit "acronis install ok mms=inactive"
  fi
  acr__status_note
  if ui_confirm "Hapus file installer dari cache (~1 GB)?" y; then
    rm -f "$bin"; rm -rf "$ACR_WORKDIR/installer-tmp"
  fi
  ui_outro "${C_GREEN}Agent terpasang.${C_RESET} Pastikan device muncul di console portal Acronis."
}

acronis_uninstall() {
  local keep confirm
  if [[ ! -x $ACR_UNINSTALLER ]]; then
    ui_error "Uninstaller tidak ditemukan: $ACR_UNINSTALLER"
    return 1
  fi
  acr__status_note
  ui_warn "Agent Acronis akan dihapus dari VM ini. Backup terjadwal untuk VM ini akan berhenti."
  ui_confirm "Lanjutkan uninstall?" n || { ui_outro "Dibatalkan."; return 0; }
  ui_text confirm "Ketik UNINSTALL untuk konfirmasi" "" "huruf besar"
  [[ $confirm == UNINSTALL ]] || { ui_outro "Konfirmasi tidak cocok. Dibatalkan."; return 0; }
  ui_select keep "Konfigurasi, log & registrasi" purge \
    "purge|Hapus semua (purge)" \
    "keep|Simpan untuk install ulang|--no-purge"
  audit "acronis uninstall start mode=$keep"
  if [[ $keep == keep ]]; then
    ui_spin "Uninstall agent (tanpa purge)" "$ACR_UNINSTALLER" -a --no-purge
  else
    ui_spin "Uninstall agent (purge)" "$ACR_UNINSTALLER" -a
  fi
  local rc=$?
  audit "acronis uninstall rc=$rc"
  if [[ $rc -ne 0 ]]; then
    ui_error "Uninstall gagal (exit $rc):
$(tail -n 5 "$UI_SPIN_LOG")"
    return "$rc"
  fi
  if systemctl is-active --quiet acronis_mms 2>/dev/null; then
    ui_warn "acronis_mms masih aktif, mungkin perlu reboot."
  fi
  ui_outro "${C_GREEN}Agent dihapus.${C_RESET}"
}

acronis_main() {
  local act
  ui_intro "Acronis agent · Linux ($OS_PRETTY)"
  ui_select act "Aksi" status \
    "status|Status agent" \
    "install|Install / registrasi agent" \
    "uninstall|Uninstall agent" \
    "back|Kembali"
  case $act in
    status) acr__status_note; ui_outro "Selesai." ;;
    install) acronis_install ;;
    uninstall) acronis_uninstall ;;
    back) return 0 ;;
  esac
}
