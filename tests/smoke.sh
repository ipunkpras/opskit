#!/usr/bin/env bash
# Smoke test non-interaktif: lib bisa di-source, validator, protokol check,
# dan laporan (HTML/TXT/JSON) terbentuk. Tidak butuh root.
set -o pipefail
OPSKIT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$OPSKIT_ROOT/linux/lib/ui.sh"
. "$OPSKIT_ROOT/linux/lib/core.sh"
. "$OPSKIT_ROOT/linux/lib/config.sh"
. "$OPSKIT_ROOT/linux/lib/platform.sh"
. "$OPSKIT_ROOT/linux/lib/report.sh"
. "$OPSKIT_ROOT/linux/modules/checklist.sh"

fails=0
t() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

OPSKIT_TMP=$(mktemp -d)
OPSKIT_AUDIT_LOG=$OPSKIT_TMP/audit.log
trap 'rm -rf "$OPSKIT_TMP"' EXIT

t "v_ipv4 valid"          '[[ -z $(v_ipv4 10.0.0.1) ]]'
t "v_ipv4 invalid"        '[[ -n $(v_ipv4 10.0.0.256) ]]'
t "v_ipv4_cidr valid"     '[[ -z $(v_ipv4_cidr 10.0.0.5/24) ]]'
t "v_ipv4_cidr invalid"   '[[ -n $(v_ipv4_cidr 10.0.0.5) ]]'
t "v_ipv4_list valid"     '[[ -z $(v_ipv4_list "1.1.1.1, 2.2.2.2") ]]'
t "v_disk_list valid"     '[[ -z $(v_disk_list 50,100) ]]'
t "v_disk_list invalid"   '[[ -n $(v_disk_list "50 GB") ]]'
t "v_routes valid"        '[[ -z $(v_routes "10.20.0.0/16 via 10.0.0.1; 10.30.0.0/16 via 10.0.0.1") ]]'
t "v_routes invalid"      '[[ -n $(v_routes "10.20.0.0 10.0.0.1") ]]'
t "v_secret8 short"       '[[ -n $(v_secret8 abc) ]]'
t "v_secret8 quote"       '[[ -n $(v_secret8 "abcdefgh\"") ]]'
t "v_secret8 ok"          '[[ -z $(v_secret8 "S3cure-Pass!") ]]'

printf 'PRTG_IPS="1.2.3.4,5.6.7.8"  # komentar\nVM_NAME_REGEX="^vm-[a-z0-9-]+$"\n' > "$OPSKIT_TMP/site.conf"
OPSKIT_CONFIG=$OPSKIT_TMP/site.conf cfg_load
t "cfg_get strips quotes & comment" '[[ $(cfg_get PRTG_IPS) == "1.2.3.4,5.6.7.8" ]]'
t "cfg_get regex"                   '[[ $(cfg_get VM_NAME_REGEX) == "^vm-[a-z0-9-]+\$" ]]'
cfg_save NEW_KEY "nilai baru"
t "cfg_save append"                 'grep -q "^NEW_KEY=\"nilai baru\"" "$OPSKIT_TMP/site.conf"'
cfg_save PRTG_IPS "9.9.9.9"
t "cfg_save replace"                '[[ $(grep -c "^PRTG_IPS=" "$OPSKIT_TMP/site.conf") == 1 ]] && grep -q "9.9.9.9" "$OPSKIT_TMP/site.conf"'

red=$(printf 'createUser opsuser SHA "rahasia123" AES "rahasia456"\nrocommunity public 1.2.3.4\ncom2sec ro 1.2.3.4 komunitas\nrouser opsuser priv\n' | ck__snmp_redact)
t "redact createUser"   '! grep -q rahasia <<< "$red"'
t "redact rocommunity"  '! grep -q "public" <<< "$red"'
t "redact com2sec"      '! grep -q komunitas <<< "$red"'
t "keep rouser"         'grep -q "rouser opsuser priv" <<< "$red"'

report_init "$OPSKIT_TMP/rep"
report_meta "Ticket Number" "SRV-00001"
report_meta "Customer Name" 'PT "Contoh" <Uji> & Co'
fake_check() { evidence_run 01-spesifikasi-vm "echo hello" echo 'hello <b>'; ck_ok "vCPU 4 = 4"; ck_fail "Disk 50 != 40"; ck_end FAIL; }
UI_TTY=1 run_check TV-02 "Technical Verification" "Spesifikasi" fake_check > /dev/null
t "run_check status"        '[[ $(report_status TV-02) == FAIL ]]'
t "run_check detail"        '[[ ${R_DETAIL[0]} == *"[FAIL] Disk 50 != 40"* ]]'
report_add TV-01 "Technical Verification" "Cluster" PASS MANUAL ""
report_finalize
t "report.html exists"      '[[ -s $OPSKIT_TMP/rep/report.html ]]'
t "html escaped"            'grep -q "&lt;Uji&gt; &amp; Co" "$OPSKIT_TMP/rep/report.html" && grep -q "hello &lt;b&gt;" "$OPSKIT_TMP/rep/report.html"'
t "summary.txt checkbox"    'grep -q "^\[x\] Cluster" "$OPSKIT_TMP/rep/summary.txt"'
t "evidence file"           'grep -q "hello <b>" "$OPSKIT_TMP/rep/evidence/01-spesifikasi-vm.txt"'
t "tar.gz exists"           '[[ -s $OPSKIT_TMP/rep.tar.gz ]]'
if python3 -c "" >/dev/null 2>&1; then
  t "results.json valid"    'python3 -m json.tool "$OPSKIT_TMP/rep/results.json" > /dev/null'
elif command -v jq >/dev/null 2>&1; then
  t "results.json valid"    'jq . "$OPSKIT_TMP/rep/results.json" > /dev/null'
else
  echo "skip results.json validation (no python3/jq)"
fi

echo
if (( fails > 0 )); then echo "$fails test gagal"; exit 1; fi
echo "Semua test lulus"
