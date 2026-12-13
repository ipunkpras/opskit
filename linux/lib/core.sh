# shellcheck shell=bash
# opskit — fungsi inti: versi, direktori kerja sementara, audit log, hak root.

OPSKIT_VERSION="0.1.0"
OPSKIT_AUDIT_LOG=${OPSKIT_AUDIT_LOG:-/var/log/opskit.log}

core_init() {
  umask 077
  OPSKIT_TMP=$(mktemp -d "${TMPDIR:-/tmp}/opskit.XXXXXX") || { echo "opskit: gagal membuat direktori sementara" >&2; exit 1; }
  trap core__cleanup EXIT
  trap ui_cancel INT TERM
}

core__cleanup() {
  ui__cursor_show 2>/dev/null
  [[ -n ${OPSKIT_TMP:-} && -d $OPSKIT_TMP ]] && rm -rf "$OPSKIT_TMP"
}

have() { command -v "$1" >/dev/null 2>&1; }

# Pengguna asli di balik sudo (untuk kepemilikan file laporan).
core_real_user() { echo "${SUDO_USER:-${USER:-root}}"; }
core_real_home() {
  local u; u=$(core_real_user)
  getent passwd "$u" 2>/dev/null | cut -d: -f6 || echo "$HOME"
}

# Catat aksi ke audit log. JANGAN pernah memasukkan rahasia ke sini.
audit() {
  { printf '%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$(core_real_user)" "$(hostname)" "$*" >> "$OPSKIT_AUDIT_LOG"; } 2>/dev/null || true
}

# Jalankan ulang dengan sudo jika bukan root.
core_require_root() {
  [[ $EUID -eq 0 ]] && return 0
  if have sudo; then
    ui_warn "opskit perlu hak root. Menjalankan ulang dengan sudo..."
    exec sudo OPSKIT_GLYPHS="${OPSKIT_GLYPHS:-}" OPSKIT_CONFIG="${OPSKIT_CONFIG:-}" bash "$OPSKIT_ROOT/linux/opskit" "$@"
  fi
  ui_error "opskit perlu hak root dan sudo tidak tersedia. Jalankan sebagai root."
  exit 1
}

# Tunggu sampai user menekan tombol.
core_pause() {
  local _k
  printf '%s%s%s  %sTekan tombol apa saja untuk kembali ke menu...%s' "$C_GRAY" "$S_BAR" "$C_RESET" "$C_DIM" "$C_RESET"
  IFS= read -r -s -n1 _k
  printf '\n'
}

# ---------------------------------------------------------------------------
# Validator untuk ui_text / ui_password. Cetak pesan error jika tidak valid.
# ---------------------------------------------------------------------------
v_required() { [[ -n ${1// /} ]] || echo "Wajib diisi"; }

v_int() { [[ $1 =~ ^[0-9]+$ && $1 -gt 0 ]] || echo "Masukkan angka bulat > 0"; }

v_number() { [[ $1 =~ ^[0-9]+([.][0-9]+)?$ ]] || echo "Masukkan angka, mis. 8 atau 0.5"; }

core_is_ipv4() {
  local ip=$1 o
  [[ $ip =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  for o in "${BASH_REMATCH[@]:1}"; do (( o <= 255 )) || return 1; done
}

v_ipv4() { core_is_ipv4 "$1" || echo "Format IPv4 tidak valid, mis. 10.10.10.1"; }

v_ipv4_cidr() {
  local ip=${1%/*} p=${1#*/}
  [[ $1 == */* ]] && core_is_ipv4 "$ip" && [[ $p =~ ^[0-9]+$ ]] && (( p >= 0 && p <= 32 )) \
    || echo "Format IP/prefix, mis. 10.10.10.5/24"
}

# Daftar IPv4 dipisah koma/spasi.
v_ipv4_list() {
  local x list=${1//,/ }
  [[ -n ${list// /} ]] || { echo "Wajib diisi minimal satu IP"; return; }
  for x in $list; do core_is_ipv4 "$x" || { echo "IP tidak valid: $x"; return; }; done
}

# Daftar ukuran disk GB dipisah koma, mis. 50,100
v_disk_list() { [[ $1 =~ ^[0-9]+(,[0-9]+)*$ ]] || echo "Format: ukuran GB dipisah koma, mis. 50,100"; }

# Static route opsional: "10.20.0.0/16 via 10.10.10.1; 10.30.0.0/16 via 10.10.10.1"
v_routes() {
  local r
  [[ -z ${1// /} || $1 == "-" ]] && return
  IFS=';' read -r -a _rs <<< "$1"
  for r in "${_rs[@]}"; do
    r=$(echo "$r" | xargs)
    [[ $r =~ ^([0-9.]+/[0-9]+)\ via\ ([0-9.]+)$ ]] || { echo "Format: <tujuan/prefix> via <gateway>; pisahkan dengan ';'"; return; }
  done
}

v_date() {
  [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$1" >/dev/null 2>&1 || echo "Format tanggal YYYY-MM-DD"
}

# Tanpa spasi atau tanda kutip, minimal 8 karakter (aturan SNMPv3).
v_secret8() {
  (( ${#1} >= 8 )) || { echo "Minimal 8 karakter"; return; }
  [[ $1 =~ [[:space:]\"\'\\] ]] && echo "Tidak boleh mengandung spasi, kutip, atau backslash"
}

v_secret_required() { [[ -n $1 ]] || echo "Wajib diisi"; }
