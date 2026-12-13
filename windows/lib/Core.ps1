# opskit - fungsi inti (Windows): versi, admin, audit log, validator, config.

$script:OpsVersion = '0.1.0'
$script:OpsDataDir = Join-Path $env:ProgramData 'opskit'
$script:OpsAuditLog = Join-Path $script:OpsDataDir 'opskit.log'

function Initialize-OpsDataDir {
    if (-not (Test-Path $script:OpsDataDir)) {
        New-Item -ItemType Directory -Path $script:OpsDataDir -Force | Out-Null
        # Hanya Administrators & SYSTEM (backup bisa berisi community SNMP).
        & icacls.exe $script:OpsDataDir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
    }
}

function Test-OpsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Catat aksi ke audit log. JANGAN pernah memasukkan rahasia ke sini.
function Write-OpsAudit([string]$Message) {
    try {
        $line = "{0}`t{1}\{2}`t{3}`t{4}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $env:USERDOMAIN, $env:USERNAME, $env:COMPUTERNAME, $Message
        Add-Content -Path $script:OpsAuditLog -Value $line -Encoding UTF8
    } catch { }
}

function Wait-OpsAnyKey {
    W ($S.Bar + '  ') DarkGray -NoNewline
    W 'Tekan tombol apa saja untuk kembali ke menu...' DarkGray -NoNewline
    $null = Read-OpsKey
    W ''
}

function Write-OpsUtf8File([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
}

# ------------------------------------------------------------- Validator --
function Test-OpsIPv4([string]$v) {
    if ($v -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
    foreach ($i in 1..4) { if ([int]$Matches[$i] -gt 255) { return $false } }
    return $true
}

$script:VRequired = { param($v) if (-not $v -or -not $v.Trim()) { 'Wajib diisi' } }
$script:VInt = { param($v) if ($v -notmatch '^\d+$' -or [int]$v -le 0) { 'Masukkan angka bulat > 0' } }
$script:VNumber = { param($v) if ($v -notmatch '^\d+(\.\d+)?$') { 'Masukkan angka, mis. 8 atau 0.5' } }
$script:VIPv4 = { param($v) if (-not (Test-OpsIPv4 $v)) { 'Format IPv4 tidak valid, mis. 10.10.10.1' } }
$script:VIPv4Cidr = {
    param($v)
    $ok = $false
    if ($v -match '^([\d.]+)/(\d+)$') { $ok = (Test-OpsIPv4 $Matches[1]) -and ([int]$Matches[2] -le 32) }
    if (-not $ok) { 'Format IP/prefix, mis. 10.10.10.5/24' }
}
$script:VIPv4List = {
    param($v)
    $items = @($v -split '[,\s]+' | Where-Object { $_ })
    if ($items.Count -eq 0) { 'Wajib diisi minimal satu IP' }
    else { foreach ($x in $items) { if (-not (Test-OpsIPv4 $x)) { 'IP tidak valid: ' + $x; break } } }
}
$script:VDiskList = { param($v) if ($v -notmatch '^\d+(,\d+)*$') { 'Format: ukuran GB dipisah koma, mis. 50,100' } }
$script:VRoutes = {
    param($v)
    if ($v -and $v -ne '-') {
        foreach ($r in ($v -split ';')) {
            if ($r.Trim() -notmatch '^[\d.]+/\d+ via [\d.]+$') { "Format: <tujuan/prefix> via <gateway>; pisahkan dengan ';'"; break }
        }
    }
}
$script:VDate = {
    param($v)
    $d = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($v, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { 'Format tanggal YYYY-MM-DD' }
}
$script:VSecretRequired = { param($v) if (-not $v) { 'Wajib diisi' } }

function Split-OpsList([string]$v) { return @($v -split '[,\s]+' | Where-Object { $_ }) }

# ---------------------------------------------------------------- Config --
# Detail internal tidak disimpan di repo; dibaca dari site.conf:
#   $env:OPSKIT_CONFIG, <repo>\config\site.conf, %ProgramData%\opskit\site.conf
$script:Cfg = @{}
$script:CfgFile = ''

function Import-OpsConfig {
    $candidates = @($env:OPSKIT_CONFIG, (Join-Path $script:OpsRoot 'config\site.conf'), (Join-Path $script:OpsDataDir 'site.conf'))
    foreach ($f in $candidates) { if ($f -and (Test-Path $f)) { $script:CfgFile = $f; break } }
    if (-not $script:CfgFile) {
        if ($env:OPSKIT_CONFIG) { $script:CfgFile = $env:OPSKIT_CONFIG } else { $script:CfgFile = Join-Path $script:OpsRoot 'config\site.conf' }
    }
    if (-not (Test-Path $script:CfgFile)) { return }
    foreach ($line in (Get-Content $script:CfgFile)) {
        if ($line -match '^\s*([A-Z][A-Z0-9_]*)=(.*)$') {
            $k = $Matches[1]; $v = $Matches[2]
            if ($v -match '^"([^"]*)"') { $v = $Matches[1] }
            elseif ($v -match "^'([^']*)'") { $v = $Matches[1] }
            else { $v = ($v -replace '#.*$', '').Trim() }
            $script:Cfg[$k] = $v
        }
    }
}

function Get-OpsCfg([string]$Key, [string]$Default = '') {
    if ($script:Cfg.ContainsKey($Key) -and $script:Cfg[$Key]) { return $script:Cfg[$Key] }
    return $Default
}

function Save-OpsCfg([string]$Key, [string]$Value) {
    $dir = Split-Path $script:CfgFile -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $lines = @()
    if (Test-Path $script:CfgFile) { $lines = @(Get-Content $script:CfgFile) }
    $entry = $Key + '="' + $Value + '"'
    $found = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('^' + $Key + '=')) { $lines[$i] = $entry; $found = $true }
    }
    if (-not $found) { $lines += $entry }
    Write-OpsUtf8File $script:CfgFile (($lines -join "`r`n") + "`r`n")
    $script:Cfg[$Key] = $Value
}

# Pakai nilai site.conf jika ada; jika tidak, tanyakan dan tawarkan simpan.
function Read-OpsCfg {
    param([string]$Key, [string]$Message, [string]$Hint = '', [scriptblock]$Validate = $null)
    $v = Get-OpsCfg $Key
    if ($v) { Write-OpsSubmitted $Message ($v + '  (site.conf)'); return $v }
    $v = Read-OpsText -Message $Message -Hint $Hint -Validate $Validate
    if (Read-OpsConfirm ('Simpan ke ' + (Split-Path $script:CfgFile -Leaf) + ' untuk pemakaian berikutnya?') $true) {
        Save-OpsCfg $Key $v
        Write-OpsLine ('Tersimpan di ' + $script:CfgFile)
    }
    return $v
}
