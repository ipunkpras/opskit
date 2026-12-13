# opskit - hasil check, Evidence, dan laporan (HTML, TXT, JSON) untuk Windows.
# Status item : PASS | FAIL | SKIPPED | PENDING
# Metode item : AUTO | MANUAL | ASSISTED

$script:EvTitle = [ordered]@{
    '01-spesifikasi-vm'        = 'Capture spesifikasi VM (CPU, Memory, Storage)'
    '02-ping-inbound-outbound' = 'Capture hasil ping inbound (external ke OS) dan outbound (OS ke external)'
    '04-login-remote'          = 'Capture hasil uji login ke customer portal & uji remote (SSH/RDP) ke VM'
    '05-jaringan'              = 'Konfigurasi jaringan (lampiran tambahan)'
    '06-snmp'                  = 'Konfigurasi & uji SNMP (lampiran tambahan)'
}

$script:Meta = [ordered]@{}
$script:Items = New-Object System.Collections.ArrayList
$script:ReportDir = ''
$script:EvOut = ''

function Initialize-OpsReport([string]$Dir) {
    $script:ReportDir = $Dir
    New-Item -ItemType Directory -Path (Join-Path $Dir 'evidence') -Force | Out-Null
}

function Set-OpsMeta([string]$Key, [string]$Value) { $script:Meta[$Key] = $Value }

function Add-OpsItem([string]$Id, [string]$Section, [string]$Label, [string]$Status, [string]$Method, [string]$Detail) {
    [void]$script:Items.Add([pscustomobject]@{ id = $Id; section = $Section; label = $Label; status = $Status; method = $Method; detail = $Detail })
}

function Get-OpsItem([string]$Id) { return $script:Items | Where-Object { $_.id -eq $Id } | Select-Object -First 1 }

function Update-OpsItem([string]$Id, [string]$Status, [string]$Method, [string]$Append) {
    $it = Get-OpsItem $Id
    if (-not $it) { return }
    $it.status = $Status; $it.method = $Method
    if ($Append) { if ($it.detail) { $it.detail += "`n" + $Append } else { $it.detail = $Append } }
}

# ---------------------------------------------------------------- Evidence --
function Get-OpsEvidenceFile([string]$Slot) {
    $f = Join-Path $script:ReportDir ('evidence\' + $Slot + '.txt')
    if (-not (Test-Path $f)) {
        $h = @(
            ('opskit v' + $script:OpsVersion + ' - Evidence Operations Checklist'),
            ('Item     : ' + $script:EvTitle[$Slot]),
            ('Hostname : ' + $env:COMPUTERNAME),
            ('Ticket   : ' + $script:Meta['Ticket Number']),
            ('WO       : ' + $script:Meta['WO Number']),
            ('Executor : ' + $script:Meta['Cloud Operations Executor']),
            ('Dibuat   : ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'))
        )
        Write-OpsUtf8File $f (($h -join "`r`n") + "`r`n")
    }
    return $f
}

# Invoke-OpsEvidence SLOT "label" { perintah }  -> output di $script:EvOut, return $true bila sukses
function Invoke-OpsEvidence([string]$Slot, [string]$Label, [scriptblock]$Command) {
    $f = Get-OpsEvidenceFile $Slot
    $ok = $true
    $global:LASTEXITCODE = 0
    try {
        $out = & $Command 2>&1 | Out-String -Width 220
        if ($LASTEXITCODE -ne 0) { $ok = $false }
    } catch {
        $out = 'ERROR: ' + $_.Exception.Message
        $ok = $false
    }
    $script:EvOut = $out
    $block = "`r`n===== [" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz') + '] PS> ' + $Label + " =====`r`n" + $out.TrimEnd() + "`r`n"
    [IO.File]::AppendAllText($f, $block, (New-Object System.Text.UTF8Encoding $false))
    return $ok
}

function Add-OpsEvidenceNote([string]$Slot, [string]$Text) {
    $f = Get-OpsEvidenceFile $Slot
    [IO.File]::AppendAllText($f, ("`r`n----- [" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $Text + "`r`n"), (New-Object System.Text.UTF8Encoding $false))
}

# ------------------------------------------------------- Protokol check --
$script:Ck = $null
function Ck-Ok([string]$t)   { [void]$script:Ck.Add(@('OK', $t)) }
function Ck-Fail([string]$t) { [void]$script:Ck.Add(@('FAIL', $t)) }
function Ck-Warn([string]$t) { [void]$script:Ck.Add(@('WARN', $t)) }
function Ck-Info([string]$t) { [void]$script:Ck.Add(@('INFO', $t)) }

function Write-OpsBadge([string]$Status) {
    $c = @{ PASS = 'Green'; FAIL = 'Red'; SKIPPED = 'Yellow'; PENDING = 'Magenta' }[$Status]
    W $Status $c
}

# Invoke-OpsCheck ID SECTION LABEL { check }   -> status: FAIL jika ada Ck-Fail.
# Check boleh mengembalikan 'PENDING' / 'SKIPPED' untuk memaksa status.
function Invoke-OpsCheck([string]$Id, [string]$Section, [string]$Label, [scriptblock]$Check) {
    $script:Ck = New-Object System.Collections.ArrayList
    Start-OpsRunning $Label
    $forced = $null
    try { $forced = & $Check | Where-Object { $_ -is [string] -and $_ -match '^(PASS|FAIL|PENDING|SKIPPED)$' } | Select-Object -Last 1 }
    catch { Ck-Fail ('Check error: ' + $_.Exception.Message) }
    $status = 'PASS'
    foreach ($l in $script:Ck) { if ($l[0] -eq 'FAIL') { $status = 'FAIL' } }
    if ($forced -and $status -ne 'FAIL') { $status = $forced }
    [Console]::SetCursorPosition(0, $script:OpsRunTop)
    [Console]::Write(' ' * (Get-OpsWidth))
    [Console]::SetCursorPosition(0, $script:OpsRunTop)
    if ($status -eq 'PASS') { W ($S.Submit + '  ') Green -NoNewline }
    elseif ($status -eq 'FAIL') { W ($S.Err + '  ') Red -NoNewline }
    else { W ($S.Warn + '  ') Yellow -NoNewline }
    W ($Label + '  ') -NoNewline
    Write-OpsBadge $status
    $detail = @()
    foreach ($l in $script:Ck) {
        $col = @{ OK = 'Green'; FAIL = 'Red'; WARN = 'Yellow'; INFO = 'DarkGray' }[$l[0]]
        W ($S.Bar + '  ') DarkGray -NoNewline; W ($l[0] + ' ') $col -NoNewline; W $l[1] DarkGray
        $detail += ('[' + $l[0] + '] ' + $l[1])
    }
    Add-OpsItem $Id $Section $Label $status 'AUTO' ($detail -join "`n")
    return $status
}

function Read-OpsManual([string]$Id, [string]$Section, [string]$Label, [string]$Hint = '') {
    if ($Hint) { Write-OpsInfo $Hint }
    $a = Read-OpsSelect $Label @((Opt 'done' 'Sudah sesuai'), (Opt 'pending' 'Belum / menyusul'), (Opt 'fail' 'Tidak sesuai'), (Opt 'na' 'Tidak berlaku (N/A)')) 'done'
    $status = @{ done = 'PASS'; pending = 'PENDING'; fail = 'FAIL'; na = 'SKIPPED' }[$a]
    $note = ''
    if ($status -ne 'PASS') { $note = Read-OpsText -Message 'Catatan (opsional)' -Hint 'Enter untuk lewati' }
    $d = ''; if ($note) { $d = 'Catatan: ' + $note }
    Add-OpsItem $Id $Section $Label $status 'MANUAL' $d
}

function Read-OpsAssist([string]$Id, [string]$Question) {
    $cur = (Get-OpsItem $Id).status
    $a = Read-OpsSelect $Question @((Opt 'yes' 'Ya, berhasil'), (Opt 'pending' 'Belum diuji'), (Opt 'no' 'Tidak berhasil')) 'yes'
    switch ($a) {
        'yes' { Update-OpsItem $Id $cur 'ASSISTED' ('[OK] Executor: ' + $Question + ' -> Ya') }
        'pending' {
            $s = 'PENDING'; if ($cur -eq 'FAIL') { $s = 'FAIL' }
            Update-OpsItem $Id $s 'ASSISTED' ('[WARN] Executor: ' + $Question + ' -> belum diuji')
        }
        'no' { Update-OpsItem $Id 'FAIL' 'ASSISTED' ('[FAIL] Executor: ' + $Question + ' -> tidak berhasil') }
    }
}

# ------------------------------------------------------------------ Output --
function ConvertTo-OpsHtml([string]$s) {
    if ($null -eq $s) { return '' }
    return $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
}

function Get-OpsCounts {
    $c = @{ PASS = 0; FAIL = 0; SKIPPED = 0; PENDING = 0 }
    foreach ($i in $script:Items) { $c[$i.status]++ }
    return $c
}

function Complete-OpsReport {
    $dir = $script:ReportDir
    $c = Get-OpsCounts
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'
    $ev = @()
    foreach ($slot in $script:EvTitle.Keys) {
        if (Test-Path (Join-Path $dir ('evidence\' + $slot + '.txt'))) {
            $ev += [pscustomobject]@{ slot = $slot; title = $script:EvTitle[$slot]; file = ('evidence/' + $slot + '.txt') }
        }
    }

    # results.json
    $obj = [ordered]@{
        tool = 'opskit'; version = $script:OpsVersion; generated_at = (Get-Date -Format o); hostname = $env:COMPUTERNAME
        meta = $script:Meta; items = @($script:Items); evidence = @($ev)
    }
    Write-OpsUtf8File (Join-Path $dir 'results.json') ($obj | ConvertTo-Json -Depth 5)

    # summary.txt
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('OPERATIONS CHECKLIST - ringkasan isian platform')
    [void]$sb.AppendLine('Dibuat oleh opskit v' + $script:OpsVersion + ' pada ' + $now)
    [void]$sb.AppendLine('')
    foreach ($k in $script:Meta.Keys) { [void]$sb.AppendLine(('{0,-28}: {1}' -f $k, $script:Meta[$k])) }
    $sec = ''
    foreach ($i in $script:Items) {
        if ($i.section -ne $sec) { $sec = $i.section; [void]$sb.AppendLine(''); [void]$sb.AppendLine('## ' + $sec) }
        $mark = '[ ]'; if ($i.status -eq 'PASS') { $mark = '[x]' } elseif ($i.status -eq 'SKIPPED') { $mark = '[-]' }
        [void]$sb.AppendLine(('{0} {1}  ({2}, {3})' -f $mark, $i.label, $i.status, $i.method))
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('Hasil: {0} PASS, {1} FAIL, {2} PENDING, {3} SKIPPED' -f $c.PASS, $c.FAIL, $c.PENDING, $c.SKIPPED))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Lampiran Evidence untuk Dokumentasi Validasi:')
    foreach ($e in $ev) { [void]$sb.AppendLine('  - ' + $e.file + '  ->  ' + $e.title) }
    [void]$sb.AppendLine('  - (manual) Capture Service End-Date layanan Customer diambil dari portal DCloud.')
    Write-OpsUtf8File (Join-Path $dir 'summary.txt') $sb.ToString()

    # report.html
    $h = New-Object System.Text.StringBuilder
    [void]$h.Append(@'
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
'@)
    [void]$h.Append('<h1>Operations Checklist</h1><div class="sub">' + (ConvertTo-OpsHtml $env:COMPUTERNAME) + ' &middot; dibuat ' + $now + ' oleh opskit v' + $script:OpsVersion + '</div>')
    [void]$h.Append('<div class="card meta">')
    foreach ($k in $script:Meta.Keys) { [void]$h.Append('<div><span>' + (ConvertTo-OpsHtml $k) + '</span>' + (ConvertTo-OpsHtml $script:Meta[$k]) + '</div>') }
    [void]$h.Append('</div><div class="stats">')
    [void]$h.Append('<div class="card stat"><b style="color:var(--ok)">' + $c.PASS + '</b>PASS</div>')
    [void]$h.Append('<div class="card stat"><b style="color:var(--bad)">' + $c.FAIL + '</b>FAIL</div>')
    [void]$h.Append('<div class="card stat"><b style="color:var(--pen)">' + $c.PENDING + '</b>PENDING</div>')
    [void]$h.Append('<div class="card stat"><b style="color:var(--warn)">' + $c.SKIPPED + '</b>SKIPPED</div></div>')
    $sec = ''
    foreach ($i in $script:Items) {
        if ($i.section -ne $sec) {
            if ($sec) { [void]$h.Append('</table></div>') }
            $sec = $i.section
            [void]$h.Append('<h2>' + (ConvertTo-OpsHtml $sec) + '</h2><div class="card"><table>')
        }
        [void]$h.Append('<tr><td class="s"><span class="pill ' + $i.status + '">' + $i.status + '</span></td><td>' + (ConvertTo-OpsHtml $i.label))
        [void]$h.Append('<div class="m">' + $i.id + ' &middot; ' + $i.method + '</div>')
        if ($i.detail) { [void]$h.Append('<pre>' + (ConvertTo-OpsHtml $i.detail) + '</pre>') }
        [void]$h.Append('</td></tr>')
    }
    if ($sec) { [void]$h.Append('</table></div>') }
    [void]$h.Append('<h2>Evidence</h2>')
    foreach ($e in $ev) {
        $txt = [IO.File]::ReadAllText((Join-Path $dir $e.file))
        [void]$h.Append('<details class="card"><summary>' + (ConvertTo-OpsHtml $e.title) + '</summary><div class="m">' + $e.file + '</div><pre>' + (ConvertTo-OpsHtml $txt) + '</pre></details>')
    }
    [void]$h.Append('<footer>Capture Service End-Date diambil manual dari portal DCloud. Status MANUAL/ASSISTED berdasarkan konfirmasi Executor.</footer></main></body></html>')
    Write-OpsUtf8File (Join-Path $dir 'report.html') $h.ToString()

    $zip = $dir + '.zip'
    if (Test-Path $zip) { Remove-Item $zip -Force }
    Compress-Archive -Path $dir -DestinationPath $zip
}
