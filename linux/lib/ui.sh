# shellcheck shell=bash
# opskit — prompt interaktif bergaya Clack untuk Bash >= 4.2, tanpa dependensi.
#
# API:
#   ui_banner "subjudul"             banner ala Vite/Astro
#   ui_intro  "judul"                ┌  judul
#   ui_outro  "pesan"                └  pesan
#   ui_info|ui_success|ui_warn|ui_error|ui_step "pesan"
#   ui_note   "judul" "baris1" "baris2" ...
#   ui_text      VAR "pesan" [default] [petunjuk] [fungsi_validasi]
#   ui_password  VAR "pesan" [fungsi_validasi]
#   ui_select    VAR "pesan" "nilai_default" "nilai|label|petunjuk" ...
#   ui_confirm   "pesan" [y|n]        -> return 0 (ya) / 1 (tidak)
#   ui_spin      "pesan" perintah [arg...]   -> rc perintah; output di $UI_SPIN_LOG
#
# Fungsi validasi menerima nilai sebagai $1 dan mencetak pesan error jika
# tidak valid (kosong = valid).
#
# Variabel lingkungan:
#   OPSKIT_GLYPHS=unicode|ascii  (default: unicode, ascii jika TERM=linux/dumb)
#   NO_COLOR=1                   matikan warna

UI_TTY=0
[[ -t 0 && -t 1 ]] && UI_TTY=1
UI_SPIN_LOG=""

ui__init() {
  local g=${OPSKIT_GLYPHS:-}
  if [[ -z $g ]]; then
    case ${TERM:-dumb} in
      linux|dumb|vt100|vt102|vt220) g=ascii ;;
      *) g=unicode ;;
    esac
  fi
  if [[ $g == ascii ]]; then
    S_START='T'; S_BAR='|'; S_END='-'; S_ACTIVE='*'; S_SUBMIT='o'; S_CANCEL='x'
    S_WARN='!'; S_INFO='i'; S_OK='+'; S_ERR='x'; S_RADIO_ON='>'; S_RADIO_OFF=' '
    S_H='-'; S_TR='+'; S_BR='+'; S_CONNECT='+'; S_MASK='*'
    UI_FRAMES=('-' '\' '|' '/')
  else
    S_START='┌'; S_BAR='│'; S_END='└'; S_ACTIVE='◆'; S_SUBMIT='◇'; S_CANCEL='■'
    S_WARN='▲'; S_INFO='●'; S_OK='◆'; S_ERR='■'; S_RADIO_ON='●'; S_RADIO_OFF='○'
    S_H='─'; S_TR='╮'; S_BR='╯'; S_CONNECT='├'; S_MASK='▪'
    UI_FRAMES=('◒' '◐' '◓' '◑')
  fi
  if [[ $UI_TTY == 1 && -z ${NO_COLOR:-} ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'; C_INV=$'\033[7m'
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'
    C_MAGENTA=$'\033[35m'; C_CYAN=$'\033[36m'; C_GRAY=$'\033[90m'
    C_BADGE=$'\033[1;30;46m'
  else
    C_RESET=''; C_BOLD=''; C_DIM=''; C_INV=''; C_RED=''; C_GREEN=''; C_YELLOW=''
    C_BLUE=''; C_MAGENTA=''; C_CYAN=''; C_GRAY=''; C_BADGE=''
  fi
}
ui__init

ui__cursor_hide() { [[ $UI_TTY == 1 ]] && printf '\033[?25l'; }
ui__cursor_show() { [[ $UI_TTY == 1 ]] && printf '\033[?25h'; }
ui__cols() { local c; c=$(tput cols 2>/dev/null) || c=80; [[ $c =~ ^[0-9]+$ ]] || c=80; echo "$c"; }

ui__need_tty() {
  if [[ $UI_TTY != 1 ]]; then
    printf 'opskit: mode interaktif memerlukan terminal (TTY).\n' >&2
    exit 2
  fi
}

# Dipanggil saat Ctrl+C.
ui_cancel() {
  ui__cursor_show
  printf '\n%s%s%s  %sDibatalkan.%s\n\n' "$C_GRAY" "$S_END" "$C_RESET" "$C_RED" "$C_RESET"
  exit 130
}

ui__bar() { printf '%s%s%s\n' "$C_GRAY" "$S_BAR" "$C_RESET"; }

ui_banner() {
  printf '\n  %s opskit %s %sv%s%s  %s\n\n' "$C_BADGE" "$C_RESET" "$C_CYAN" "${OPSKIT_VERSION:-dev}" "$C_RESET" "${C_DIM}${1:-}${C_RESET}"
}

ui_intro() { printf '%s%s%s  %s %s %s\n' "$C_GRAY" "$S_START" "$C_RESET" "$C_INV" "$1" "$C_RESET"; }

ui_outro() {
  ui__bar
  printf '%s%s%s  %s\n\n' "$C_GRAY" "$S_END" "$C_RESET" "$1"
}

# ui__block SIMBOL_BERWARNA "pesan multi-baris"
ui__block() {
  local sym=$1 msg=$2 first=1 line
  ui__bar
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $first == 1 ]]; then
      printf '%s  %s\n' "$sym" "$line"; first=0
    else
      printf '%s%s%s  %s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "$line"
    fi
  done <<< "$msg"
}

ui_info()    { ui__block "${C_BLUE}${S_INFO}${C_RESET}" "$1"; }
ui_success() { ui__block "${C_GREEN}${S_OK}${C_RESET}" "$1"; }
ui_warn()    { ui__block "${C_YELLOW}${S_WARN}${C_RESET}" "$1"; }
ui_error()   { ui__block "${C_RED}${S_ERR}${C_RESET}" "$1"; }
ui_step()    { ui__block "${C_GREEN}${S_SUBMIT}${C_RESET}" "$1"; }
# Baris lanjutan (│  teks) tanpa spasi tambahan.
ui_line()    { printf '%s%s%s  %s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "$1"; }

ui_note() {
  local title=$1; shift
  local l w=${#title} i pad
  for l in "$@"; do (( ${#l} > w )) && w=${#l}; done
  w=$(( w + 2 ))
  local hline=""
  for (( i = 0; i < w - ${#title} - 1; i++ )); do hline+="$S_H"; done
  ui__bar
  printf '%s%s%s  %s %s%s%s%s\n' "$C_GREEN" "$S_SUBMIT" "$C_RESET" "$title" "$C_GRAY" "$hline" "$S_TR" "$C_RESET"
  printf -v pad '%*s' "$(( w + 2 ))" ''
  printf '%s%s%s%s%s%s%s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "$pad" "$C_GRAY" "$S_BAR" "$C_RESET"
  for l in "$@"; do
    printf -v pad '%*s' "$(( w - ${#l} ))" ''
    printf '%s%s%s  %s%s%s%s%s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "${C_DIM}${l}${C_RESET}" "$pad" "$C_GRAY" "$S_BAR" "$C_RESET"
  done
  printf -v pad '%*s' "$(( w + 2 ))" ''
  printf '%s%s%s%s%s%s%s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "$pad" "$C_GRAY" "$S_BAR" "$C_RESET"
  hline=""
  for (( i = 0; i < w + 2; i++ )); do hline+="$S_H"; done
  printf '%s%s%s%s%s\n' "$C_GRAY" "$S_CONNECT" "$hline" "$S_BR" "$C_RESET"
}

# Tampilan prompt yang sudah dijawab.
ui__submitted() {
  printf '%s%s%s  %s\n' "$C_GREEN" "$S_SUBMIT" "$C_RESET" "$1"
  printf '%s%s%s  %s\n' "$C_GRAY" "$S_BAR" "$C_RESET" "${C_DIM}$2${C_RESET}"
}

ui_text() {
  local __var=$1 msg=$2 def=${3:-} hint=${4:-} vfn=${5:-}
  local val=$def err="" sym barc bottom prompt
  ui__need_tty
  while true; do
    if [[ -n $err ]]; then sym="${C_YELLOW}${S_WARN}"; barc=$C_YELLOW; else sym="${C_CYAN}${S_ACTIVE}"; barc=$C_CYAN; fi
    ui__bar
    printf '%s%s  %s\n' "$sym" "$C_RESET" "$msg"
    bottom="${barc}${S_END}${C_RESET}"
    if [[ -n $err ]]; then bottom+="  ${C_YELLOW}${err}${C_RESET}"
    elif [[ -n $hint ]]; then bottom+="  ${C_DIM}${hint}${C_RESET}"; fi
    printf '\n%s\033[1A\r' "$bottom"
    if [[ -n $C_RESET ]]; then
      prompt=$'\001'"${barc}"$'\002'"${S_BAR}"$'\001'"${C_RESET}"$'\002'"  "
    else
      prompt="${S_BAR}  "
    fi
    IFS= read -r -e -p "$prompt" -i "$val" val || ui_cancel
    [[ -z $val ]] && val=$def
    err=""
    [[ -n $vfn ]] && err=$("$vfn" "$val")
    printf '\r\033[3A\033[J'
    if [[ -z $err ]]; then
      ui__bar
      ui__submitted "$msg" "${val:-(kosong)}"
      printf -v "$__var" '%s' "$val"
      return 0
    fi
  done
}

ui_password() {
  local __var=$1 msg=$2 vfn=${3:-}
  local s ch err="" sym barc bottom
  ui__need_tty
  while true; do
    if [[ -n $err ]]; then sym="${C_YELLOW}${S_WARN}"; barc=$C_YELLOW; else sym="${C_CYAN}${S_ACTIVE}"; barc=$C_CYAN; fi
    ui__bar
    printf '%s%s  %s\n' "$sym" "$C_RESET" "$msg"
    bottom="${barc}${S_END}${C_RESET}"
    [[ -n $err ]] && bottom+="  ${C_YELLOW}${err}${C_RESET}"
    printf '\n%s\033[1A\r%s%s%s  ' "$bottom" "$barc" "$S_BAR" "$C_RESET"
    s=""
    while IFS= read -r -s -n1 ch; do
      if [[ -z $ch ]]; then break
      elif [[ $ch == $'\x7f' || $ch == $'\b' ]]; then
        [[ -n $s ]] && { s=${s%?}; printf '\b \b'; }
      elif [[ $ch == $'\033' ]]; then
        read -r -s -n2 -t 0.05 _ 2>/dev/null
      else
        s+=$ch; printf '%s' "$S_MASK"
      fi
    done
    printf '\n'
    err=""
    [[ -n $vfn ]] && err=$("$vfn" "$s")
    printf '\r\033[3A\033[J'
    if [[ -z $err ]]; then
      ui__bar
      ui__submitted "$msg" "${S_MASK}${S_MASK}${S_MASK}${S_MASK}${S_MASK}${S_MASK}${S_MASK}${S_MASK}"
      printf -v "$__var" '%s' "$s"
      return 0
    fi
  done
}

# Baca satu tombol: echo up|down|left|right|enter|space|<karakter>
ui__key() {
  local k rest
  IFS= read -r -s -n1 k || { echo eof; return; }
  if [[ $k == $'\033' ]]; then
    read -r -s -n2 -t 0.05 rest 2>/dev/null
    case $rest in
      '[A'|'OA') echo up ;;
      '[B'|'OB') echo down ;;
      '[C'|'OC') echo right ;;
      '[D'|'OD') echo left ;;
      *) echo esc ;;
    esac
    return
  fi
  case $k in
    '') echo enter ;;
    ' ') echo space ;;
    $'\t') echo right ;;
    *) printf '%s\n' "$k" ;;
  esac
}

ui_select() {
  local __var=$1 msg=$2 def=$3; shift 3
  local -a vals=() labels=() hints=()
  local o v l h i cur=0 n key line
  for o in "$@"; do
    IFS='|' read -r v l h <<< "$o"
    vals+=("$v"); labels+=("$l"); hints+=("$h")
  done
  n=${#vals[@]}
  for (( i = 0; i < n; i++ )); do [[ ${vals[i]} == "$def" ]] && cur=$i; done
  ui__need_tty
  ui__cursor_hide
  local first=1
  while true; do
    if [[ $first == 0 ]]; then printf '\r\033[%dA\033[J' "$(( n + 2 ))"; fi
    first=0
    ui__bar
    printf '%s%s%s  %s\n' "$C_CYAN" "$S_ACTIVE" "$C_RESET" "$msg"
    for (( i = 0; i < n; i++ )); do
      if (( i == cur )); then
        line="${C_GREEN}${S_RADIO_ON}${C_RESET} ${labels[i]}"
        [[ -n ${hints[i]} ]] && line+=" ${C_DIM}(${hints[i]})${C_RESET}"
      else
        line="${C_DIM}${S_RADIO_OFF} ${labels[i]}${C_RESET}"
      fi
      printf '%s%s%s  %s\n' "$C_CYAN" "$S_BAR" "$C_RESET" "$line"
    done
    printf '%s%s%s' "$C_CYAN" "$S_END" "$C_RESET"
    key=$(ui__key)
    case $key in
      up|k|left) cur=$(( (cur - 1 + n) % n )) ;;
      down|j|right) cur=$(( (cur + 1) % n )) ;;
      [1-9]) (( key <= n )) && cur=$(( key - 1 )) ;;
      enter|space) break ;;
      eof) ui_cancel ;;
    esac
  done
  printf '\r\033[%dA\033[J' "$(( n + 2 ))"
  ui__cursor_show
  ui__bar
  ui__submitted "$msg" "${labels[cur]}"
  printf -v "$__var" '%s' "${vals[cur]}"
}

ui_confirm() {
  local msg=$1 def=${2:-y} cur key yes no
  [[ $def == y ]] && cur=0 || cur=1
  ui__need_tty
  ui__cursor_hide
  local first=1
  while true; do
    [[ $first == 0 ]] && printf '\r\033[3A\033[J'
    first=0
    ui__bar
    printf '%s%s%s  %s\n' "$C_CYAN" "$S_ACTIVE" "$C_RESET" "$msg"
    if (( cur == 0 )); then
      yes="${C_GREEN}${S_RADIO_ON}${C_RESET} Ya"; no="${C_DIM}${S_RADIO_OFF} Tidak${C_RESET}"
    else
      yes="${C_DIM}${S_RADIO_OFF} Ya${C_RESET}"; no="${C_GREEN}${S_RADIO_ON}${C_RESET} Tidak"
    fi
    printf '%s%s%s  %s %s/%s %s\n' "$C_CYAN" "$S_BAR" "$C_RESET" "$yes" "$C_DIM" "$C_RESET" "$no"
    printf '%s%s%s' "$C_CYAN" "$S_END" "$C_RESET"
    key=$(ui__key)
    case $key in
      left|right|up|down|h|l|k|j) cur=$(( 1 - cur )) ;;
      y|Y) cur=0; break ;;
      n|N) cur=1; break ;;
      enter|space) break ;;
      eof) ui_cancel ;;
    esac
  done
  printf '\r\033[3A\033[J'
  ui__cursor_show
  ui__bar
  if (( cur == 0 )); then ui__submitted "$msg" "Ya"; return 0; fi
  ui__submitted "$msg" "Tidak"
  return 1
}

# ui_spin "pesan" perintah [arg...]
# Menjalankan perintah di latar belakang dengan spinner. Output perintah
# ditulis ke $UI_SPIN_LOG. Jika UI_SPIN_STATUS berisi nama fungsi, fungsi itu
# dipanggil tiap putaran (argumen: path log) untuk teks status tambahan.
# UI_SPIN_NOEND=1: jangan cetak baris akhir (pemanggil mencetak sendiri).
ui_spin() {
  local msg=$1; shift
  local pid rc i=0 t0=$SECONDS extra cols maxx el
  UI_SPIN_LOG=$(mktemp "${OPSKIT_TMP:-/tmp}/spin.XXXXXX")
  "$@" > "$UI_SPIN_LOG" 2>&1 < /dev/null &
  pid=$!
  cols=$(ui__cols)
  ui__bar
  ui__cursor_hide
  while kill -0 "$pid" 2>/dev/null; do
    el=$(( SECONDS - t0 ))
    extra="${el}s"
    if [[ -n ${UI_SPIN_STATUS:-} ]]; then extra="$("$UI_SPIN_STATUS" "$UI_SPIN_LOG") · ${el}s"; fi
    maxx=$(( cols - ${#msg} - 8 ))
    (( maxx < 0 )) && maxx=0
    (( ${#extra} > maxx )) && extra=${extra:0:maxx}
    printf '\r\033[K%s%s%s  %s %s' "$C_MAGENTA" "${UI_FRAMES[i % ${#UI_FRAMES[@]}]}" "$C_RESET" "$msg" "${C_DIM}${extra}${C_RESET}"
    i=$(( i + 1 ))
    sleep 0.12
  done
  wait "$pid"; rc=$?
  ui__cursor_show
  printf '\r\033[K'
  if [[ ${UI_SPIN_NOEND:-0} != 1 ]]; then
    el=$(( SECONDS - t0 ))
    if [[ $rc == 0 ]]; then
      printf '%s%s%s  %s %s\n' "$C_GREEN" "$S_SUBMIT" "$C_RESET" "$msg" "${C_DIM}${el}s${C_RESET}"
    else
      printf '%s%s%s  %s %s\n' "$C_RED" "$S_ERR" "$C_RESET" "$msg" "${C_RED}gagal (exit ${rc})${C_RESET}"
    fi
  fi
  return "$rc"
}
