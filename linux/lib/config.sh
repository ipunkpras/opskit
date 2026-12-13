# shellcheck shell=bash
# opskit — konfigurasi situs (site.conf).
#
# Detail internal (IP PRTG, regex penamaan VM, URL portal) TIDAK disimpan di
# repo. Nilainya dibaca dari site.conf; jika kosong, ditanyakan saat runtime
# dan bisa disimpan. Urutan pencarian:
#   1. $OPSKIT_CONFIG
#   2. <repo>/config/site.conf
#   3. /etc/opskit/site.conf
# Format: KEY="nilai" per baris. File ini tidak pernah dieksekusi (di-parse).

declare -A CFG=()
CFG_FILE=""

cfg_load() {
  local f line k v re_dq='^"([^"]*)"' re_sq="^'([^']*)'"
  for f in "${OPSKIT_CONFIG:-}" "$OPSKIT_ROOT/config/site.conf" /etc/opskit/site.conf; do
    [[ -n $f && -f $f ]] && { CFG_FILE=$f; break; }
  done
  [[ -z $CFG_FILE ]] && CFG_FILE="${OPSKIT_CONFIG:-$OPSKIT_ROOT/config/site.conf}"
  [[ -f $CFG_FILE ]] || return 0
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line =~ ^[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]] || continue
    k=${BASH_REMATCH[1]}; v=${BASH_REMATCH[2]}
    if [[ $v =~ $re_dq || $v =~ $re_sq ]]; then
      v=${BASH_REMATCH[1]}
    else
      v=${v%%#*}
      v=${v%"${v##*[![:space:]]}"}
    fi
    CFG[$k]=$v
  done < "$CFG_FILE"
}

cfg_get() { local v=${CFG[$1]:-}; echo "${v:-${2:-}}"; }

cfg_save() {
  local key=$1 val=$2 tmp
  mkdir -p "$(dirname "$CFG_FILE")" || return 1
  touch "$CFG_FILE" && chmod 600 "$CFG_FILE"
  tmp=$(mktemp "$OPSKIT_TMP/cfg.XXXXXX")
  awk -v k="$key" -v v="$val" '
    BEGIN { done = 0 }
    $0 ~ "^"k"=" { print k "=\"" v "\""; done = 1; next }
    { print }
    END { if (!done) print k "=\"" v "\"" }' "$CFG_FILE" > "$tmp" && cat "$tmp" > "$CFG_FILE"
  CFG[$key]=$val
}

# cfg_ask VAR KEY "pesan" [petunjuk] [validator]
# Pakai nilai dari site.conf jika ada; jika tidak, tanyakan dan tawarkan simpan.
cfg_ask() {
  local __var=$1 key=$2 msg=$3 hint=${4:-} vfn=${5:-} val
  val=$(cfg_get "$key")
  if [[ -n $val ]]; then
    ui__bar
    ui__submitted "$msg" "$val  (site.conf)"
    printf -v "$__var" '%s' "$val"
    return 0
  fi
  ui_text val "$msg" "" "$hint" "$vfn"
  if ui_confirm "Simpan ke $(basename "$CFG_FILE") untuk pemakaian berikutnya?" y; then
    cfg_save "$key" "$val" && ui_line "${C_DIM}Tersimpan di $CFG_FILE${C_RESET}"
  fi
  printf -v "$__var" '%s' "$val"
}
