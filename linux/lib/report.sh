# shellcheck shell=bash
# opskit — hasil check, Evidence, dan laporan (HTML, TXT, JSON).
#
# Status item : PASS | FAIL | SKIPPED | PENDING
# Metode item : AUTO (dicek script) | MANUAL (dikonfirmasi Executor) |
#               ASSISTED (bukti dikumpulkan script, dikonfirmasi Executor)

declare -A EV_TITLE=(
  [01-spesifikasi-vm]="Capture spesifikasi VM (CPU, Memory, Storage)"
  [02-ping-inbound-outbound]="Capture hasil ping inbound (external ke OS) dan outbound (OS ke external)"
  [04-login-remote]="Capture hasil uji login ke customer portal & uji remote (SSH/RDP) ke VM"
  [05-jaringan]="Konfigurasi jaringan (lampiran tambahan)"
  [06-snmp]="Konfigurasi & uji SNMP (lampiran tambahan)"
)
EV_ORDER=(01-spesifikasi-vm 02-ping-inbound-outbound 04-login-remote 05-jaringan 06-snmp)

declare -A META=()
META_ORDER=()
R_ID=(); R_SECTION=(); R_LABEL=(); R_STATUS=(); R_METHOD=(); R_DETAIL=()
REPORT_DIR=""

report_init() {
  REPORT_DIR=$1
  mkdir -p "$REPORT_DIR/evidence" || return 1
  chmod 700 "$REPORT_DIR"
}

report_meta() { [[ -z ${META[$1]+x} ]] && META_ORDER+=("$1"); META[$1]=$2; }

report_add() {
  R_ID+=("$1"); R_SECTION+=("$2"); R_LABEL+=("$3"); R_STATUS+=("$4"); R_METHOD+=("$5"); R_DETAIL+=("$6")
}

report__idx() {
  local i
  for i in "${!R_ID[@]}"; do [[ ${R_ID[i]} == "$1" ]] && { echo "$i"; return 0; }; done
  return 1
}

# report_update ID STATUS METHOD "detail tambahan"
report_update() {
  local i; i=$(report__idx "$1") || return 1
  R_STATUS[i]=$2; R_METHOD[i]=$3
  [[ -n $4 ]] && R_DETAIL[i]+=$'\n'"$4"
}

report_status() { local i; i=$(report__idx "$1") || return 1; echo "${R_STATUS[i]}"; }

# ---------------------------------------------------------------- Evidence --
evidence__file() {
  local f="$REPORT_DIR/evidence/$1.txt"
  if [[ ! -f $f ]]; then
    {
      echo "opskit v$OPSKIT_VERSION — Evidence Operations Checklist"
      echo "Item     : ${EV_TITLE[$1]:-$1}"
      echo "Hostname : $(hostname)"
      echo "Ticket   : ${META[Ticket Number]:-}"
      echo "WO       : ${META[WO Number]:-}"
      echo "Executor : ${META[Cloud Operations Executor]:-}"
      echo "Dibuat   : $(date '+%F %T %Z')"
    } > "$f"
  fi
  echo "$f"
}

# evidence_run SLOT "label perintah" perintah [arg...]
# Output perintah dicatat ke file Evidence dan disimpan di $EV_OUT.
evidence_run() {
  local slot=$1 label=$2 f rc; shift 2
  f=$(evidence__file "$slot")
  EV_OUT=$("$@" 2>&1); rc=$?
  {
    printf '\n===== [%s] $ %s =====\n' "$(date '+%F %T %Z')" "$label"
    printf '%s\n' "$EV_OUT"
    printf '[exit %s]\n' "$rc"
  } >> "$f"
  return "$rc"
}

# evidence_note SLOT "teks"
evidence_note() {
  local f; f=$(evidence__file "$1")
  printf '\n----- [%s] %s\n' "$(date '+%F %T %Z')" "$2" >> "$f"
}

# ------------------------------------------- Protokol check (di subshell) --
ck_ok()   { printf '@@LINE|OK|%s\n' "$*"; }
ck_fail() { printf '@@LINE|FAIL|%s\n' "$*"; }
ck_warn() { printf '@@LINE|WARN|%s\n' "$*"; }
ck_info() { printf '@@LINE|INFO|%s\n' "$*"; }
ck_end()  { printf '@@RESULT|%s\n' "$1"; }

report__badge() {
  case $1 in
    PASS) printf '%sPASS%s' "$C_GREEN" "$C_RESET" ;;
    FAIL) printf '%sFAIL%s' "$C_RED" "$C_RESET" ;;
    SKIPPED) printf '%sSKIPPED%s' "$C_YELLOW" "$C_RESET" ;;
    PENDING) printf '%sPENDING%s' "$C_MAGENTA" "$C_RESET" ;;
    *) printf '%s' "$1" ;;
  esac
}

report__sym() {
  case $1 in
    PASS) printf '%s%s%s' "$C_GREEN" "$S_SUBMIT" "$C_RESET" ;;
    FAIL) printf '%s%s%s' "$C_RED" "$S_ERR" "$C_RESET" ;;
    *) printf '%s%s%s' "$C_YELLOW" "$S_WARN" "$C_RESET" ;;
  esac
}

# run_check ID SECTION "label" fungsi [arg...]
run_check() {
  local id=$1 section=$2 label=$3; shift 3
  local line kind text status="" detail="" col
  UI_SPIN_NOEND=1 ui_spin "$label" "$@"
  local -a lines=()
  while IFS= read -r line; do
    case $line in
      @@LINE\|*) lines+=("${line#@@LINE|}") ;;
      @@RESULT\|*) status=${line#@@RESULT|} ;;
    esac
  done < "$UI_SPIN_LOG"
  if [[ -z $status ]]; then
    status=FAIL
    lines+=("FAIL|Check berhenti tanpa hasil: $(tail -n 3 "$UI_SPIN_LOG" | tr '\n' ' ')")
  fi
  printf '%s  %s  %s\n' "$(report__sym "$status")" "$label" "$(report__badge "$status")"
  for line in "${lines[@]}"; do
    kind=${line%%|*}; text=${line#*|}
    case $kind in
      OK) col=$C_GREEN ;; FAIL) col=$C_RED ;; WARN) col=$C_YELLOW ;; *) col=$C_DIM ;;
    esac
    ui_line "${col}${kind}${C_RESET} ${C_DIM}${text}${C_RESET}"
    detail+="${detail:+$'\n'}[$kind] $text"
  done
  report_add "$id" "$section" "$label" "$status" AUTO "$detail"
  CHECK_STATUS=$status
}

# ask_manual ID SECTION "label" ["petunjuk"]
ask_manual() {
  local id=$1 section=$2 label=$3 hint=${4:-} ans status note=""
  [[ -n $hint ]] && ui_info "${C_DIM}${hint}${C_RESET}"
  ui_select ans "$label" "done" \
    "done|Sudah sesuai" \
    "pending|Belum / menyusul" \
    "fail|Tidak sesuai" \
    "na|Tidak berlaku (N/A)"
  case $ans in
    done) status=PASS ;; pending) status=PENDING ;; fail) status=FAIL ;; na) status=SKIPPED ;;
  esac
  if [[ $status != PASS ]]; then
    ui_text note "Catatan (opsional)" "" "Enter untuk lewati"
  fi
  report_add "$id" "$section" "$label" "$status" MANUAL "${note:+Catatan: $note}"
}

# assist_confirm ID "pertanyaan konfirmasi"
# Item AUTO yang butuh konfirmasi Executor -> metode ASSISTED.
assist_confirm() {
  local id=$1 q=$2 ans cur
  cur=$(report_status "$id")
  ui_select ans "$q" yes \
    "yes|Ya, berhasil" \
    "pending|Belum diuji" \
    "no|Tidak berhasil"
  case $ans in
    yes) [[ $cur == PASS ]] && report_update "$id" PASS ASSISTED "[OK] Executor: $q -> Ya" \
                            || report_update "$id" "$cur" ASSISTED "[OK] Executor: $q -> Ya" ;;
    pending) [[ $cur == FAIL ]] && report_update "$id" FAIL ASSISTED "[WARN] Executor: $q -> belum diuji" \
                                || report_update "$id" PENDING ASSISTED "[WARN] Executor: $q -> belum diuji" ;;
    no) report_update "$id" FAIL ASSISTED "[FAIL] Executor: $q -> tidak berhasil" ;;
  esac
}

# ------------------------------------------------------------------ Output --
report__h() {
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

report__j() {
  local s
  s=$(printf '%s' "$1" | tr -d '\000-\010\013\014\016-\037')
  s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  printf '"%s"' "$s"
}

report__counts() {
  local s p=0 f=0 k=0 n=0
  for s in "${R_STATUS[@]}"; do
    case $s in PASS) p=$((p+1)) ;; FAIL) f=$((f+1)) ;; SKIPPED) k=$((k+1)) ;; PENDING) n=$((n+1)) ;; esac
  done
  echo "$p $f $k $n"
}

report__json() {
  local i k first=1 slot
  {
    printf '{\n  "tool": "opskit",\n  "version": %s,\n  "generated_at": %s,\n  "hostname": %s,\n  "meta": {' \
      "$(report__j "$OPSKIT_VERSION")" "$(report__j "$(date -Iseconds)")" "$(report__j "$(hostname)")"
    for k in "${META_ORDER[@]}"; do
      [[ $first == 1 ]] && first=0 || printf ','
      printf '\n    %s: %s' "$(report__j "$k")" "$(report__j "${META[$k]}")"
    done
    printf '\n  },\n  "items": ['
    first=1
    for i in "${!R_ID[@]}"; do
      [[ $first == 1 ]] && first=0 || printf ','
      printf '\n    {"id": %s, "section": %s, "label": %s, "status": %s, "method": %s, "detail": %s}' \
        "$(report__j "${R_ID[i]}")" "$(report__j "${R_SECTION[i]}")" "$(report__j "${R_LABEL[i]}")" \
        "$(report__j "${R_STATUS[i]}")" "$(report__j "${R_METHOD[i]}")" "$(report__j "${R_DETAIL[i]}")"
    done
    printf '\n  ],\n  "evidence": ['
    first=1
    for slot in "${EV_ORDER[@]}"; do
      [[ -f $REPORT_DIR/evidence/$slot.txt ]] || continue
      [[ $first == 1 ]] && first=0 || printf ','
      printf '\n    {"slot": %s, "title": %s, "file": %s}' "$(report__j "$slot")" "$(report__j "${EV_TITLE[$slot]}")" "$(report__j "evidence/$slot.txt")"
    done
    printf '\n  ]\n}\n'
  } > "$REPORT_DIR/results.json"
}

report__summary() {
  local i k mark sec="" c
  read -r -a c <<< "$(report__counts)"
  {
    echo "OPERATIONS CHECKLIST — ringkasan isian platform"
    echo "Dibuat oleh opskit v$OPSKIT_VERSION pada $(date '+%F %T %Z')"
    echo
    for k in "${META_ORDER[@]}"; do printf '%-28s: %s\n' "$k" "${META[$k]}"; done
    echo
    for i in "${!R_ID[@]}"; do
      if [[ ${R_SECTION[i]} != "$sec" ]]; then sec=${R_SECTION[i]}; echo; echo "## $sec"; fi
      case ${R_STATUS[i]} in PASS) mark='[x]' ;; SKIPPED) mark='[-]' ;; *) mark='[ ]' ;; esac
      printf '%s %s  (%s, %s)\n' "$mark" "${R_LABEL[i]}" "${R_STATUS[i]}" "${R_METHOD[i]}"
    done
    echo
    echo "Hasil: ${c[0]} PASS, ${c[1]} FAIL, ${c[3]} PENDING, ${c[2]} SKIPPED"
    echo
    echo "Lampiran Evidence untuk Dokumentasi Validasi:"
    for k in "${EV_ORDER[@]}"; do
      [[ -f $REPORT_DIR/evidence/$k.txt ]] && printf '  - evidence/%s.txt  ->  %s\n' "$k" "${EV_TITLE[$k]}"
    done
    echo "  - (manual) Capture Service End-Date layanan Customer diambil dari portal DCloud."
  } > "$REPORT_DIR/summary.txt"
}

report__html() {
  local i k sec="" slot c cls
  read -r -a c <<< "$(report__counts)"
  {
    cat <<'EOF'
<!DOCTYPE html>
<html lang="id"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Operations Checklist</title>
<style>
:root{--bg:#0f1115;--card:#171a21;--line:#262b36;--fg:#e6e8ee;--mut:#8b93a7;--ok:#3ecf8e;--bad:#f2555a;--warn:#f5a524;--pen:#b48cf2;--acc:#38bdf8}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:980px;margin:0 auto;padding:32px 20px 64px}
h1{font-size:22px;margin:0 0 4px}h2{font-size:15px;margin:28px 0 10px;color:var(--acc);text-transform:uppercase;letter-spacing:.06em}
.sub{color:var(--mut);margin-bottom:20px}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px}
.meta{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:8px 24px}.meta div span{display:block;color:var(--mut);font-size:12px}
.stats{display:flex;gap:12px;margin:16px 0}.stat{flex:1;text-align:center}.stat b{display:block;font-size:24px}
table{width:100%;border-collapse:collapse}td{padding:10px 8px;border-top:1px solid var(--line);vertical-align:top}
td.s{width:96px}.pill{display:inline-block;padding:2px 8px;border-radius:999px;font-size:12px;font-weight:600}
.PASS{background:#3ecf8e22;color:var(--ok)}.FAIL{background:#f2555a22;color:var(--bad)}.SKIPPED{background:#f5a52422;color:var(--warn)}.PENDING{background:#b48cf222;color:var(--pen)}
.m{color:var(--mut);font-size:12px}pre{white-space:pre-wrap;word-break:break-word;background:#0b0d11;border:1px solid var(--line);border-radius:8px;padding:12px;font:12px/1.45 ui-monospace,Consolas,monospace;margin:8px 0 0}
details{margin:10px 0}summary{cursor:pointer;font-weight:600}footer{color:var(--mut);margin-top:32px;font-size:12px}
</style></head><body><main>
EOF
    printf '<h1>Operations Checklist</h1><div class="sub">%s · dibuat %s oleh opskit v%s</div>\n' \
      "$(hostname | report__h)" "$(date '+%F %T %Z')" "$OPSKIT_VERSION"
    printf '<div class="card meta">\n'
    for k in "${META_ORDER[@]}"; do
      printf '<div><span>%s</span>%s</div>\n' "$(printf '%s' "$k" | report__h)" "$(printf '%s' "${META[$k]}" | report__h)"
    done
    printf '</div>\n<div class="stats">'
    printf '<div class="card stat"><b style="color:var(--ok)">%s</b>PASS</div>' "${c[0]}"
    printf '<div class="card stat"><b style="color:var(--bad)">%s</b>FAIL</div>' "${c[1]}"
    printf '<div class="card stat"><b style="color:var(--pen)">%s</b>PENDING</div>' "${c[3]}"
    printf '<div class="card stat"><b style="color:var(--warn)">%s</b>SKIPPED</div></div>\n' "${c[2]}"
    for i in "${!R_ID[@]}"; do
      if [[ ${R_SECTION[i]} != "$sec" ]]; then
        [[ -n $sec ]] && printf '</table></div>\n'
        sec=${R_SECTION[i]}
        printf '<h2>%s</h2><div class="card"><table>\n' "$(printf '%s' "$sec" | report__h)"
      fi
      cls=${R_STATUS[i]}
      printf '<tr><td class="s"><span class="pill %s">%s</span></td><td>%s<div class="m">%s · %s</div>' \
        "$cls" "$cls" "$(printf '%s' "${R_LABEL[i]}" | report__h)" "${R_ID[i]}" "${R_METHOD[i]}"
      [[ -n ${R_DETAIL[i]} ]] && printf '<pre>%s</pre>' "$(printf '%s' "${R_DETAIL[i]}" | report__h)"
      printf '</td></tr>\n'
    done
    [[ -n $sec ]] && printf '</table></div>\n'
    printf '<h2>Evidence</h2>\n'
    for slot in "${EV_ORDER[@]}"; do
      [[ -f $REPORT_DIR/evidence/$slot.txt ]] || continue
      printf '<details class="card"><summary>%s</summary><div class="m">evidence/%s.txt</div><pre>' \
        "$(printf '%s' "${EV_TITLE[$slot]}" | report__h)" "$slot"
      report__h < "$REPORT_DIR/evidence/$slot.txt"
      printf '</pre></details>\n'
    done
    printf '<footer>Capture Service End-Date diambil manual dari portal DCloud. Laporan ini dibuat otomatis; status MANUAL/ASSISTED berdasarkan konfirmasi Executor.</footer>\n'
    printf '</main></body></html>\n'
  } > "$REPORT_DIR/report.html"
}

# report_finalize -> menulis report.html, summary.txt, results.json dan arsip .tar.gz
report_finalize() {
  local owner base
  report__json
  report__summary
  report__html
  base=$(basename "$REPORT_DIR")
  tar -C "$(dirname "$REPORT_DIR")" -czf "$REPORT_DIR.tar.gz" "$base" 2>/dev/null
  owner=$(core_real_user)
  if [[ $EUID -eq 0 && $owner != root ]]; then
    chown -R "$owner": "$REPORT_DIR" "$REPORT_DIR.tar.gz" 2>/dev/null
  fi
}
