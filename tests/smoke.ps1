# Smoke test non-interaktif untuk lib Windows: validator, config, check
# read-only, dan laporan. Tidak butuh Administrator.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:OpsRoot = $root
. (Join-Path $root 'windows\lib\UI.ps1')
. (Join-Path $root 'windows\lib\Core.ps1')
. (Join-Path $root 'windows\lib\Report.ps1')
. (Join-Path $root 'windows\modules\Checklist.ps1')
. (Join-Path $root 'windows\modules\Snmp.ps1')
. (Join-Path $root 'windows\modules\Acronis.ps1')
Initialize-OpsUI

$script:fails = 0
function T([string]$Name, [scriptblock]$Cond) {
    $ok = $false
    try { $ok = [bool](& $Cond) } catch { $ok = $false }
    if ($ok) { Write-Host ('ok   ' + $Name) } else { Write-Host ('FAIL ' + $Name); $script:fails++ }
}

T 'VIPv4 valid'        { -not (& $script:VIPv4 '10.0.0.1') }
T 'VIPv4 invalid'      { [bool](& $script:VIPv4 '10.0.0.256') }
T 'VIPv4Cidr valid'    { -not (& $script:VIPv4Cidr '10.0.0.5/24') }
T 'VIPv4Cidr invalid'  { [bool](& $script:VIPv4Cidr '10.0.0.5') }
T 'VIPv4List valid'    { -not (& $script:VIPv4List '1.1.1.1, 2.2.2.2') }
T 'VIPv4List invalid'  { [bool](& $script:VIPv4List '1.1.1.1,x') }
T 'VDiskList'          { -not (& $script:VDiskList '50,100') -and (& $script:VDiskList '50 GB') }
T 'VRoutes'            { -not (& $script:VRoutes '10.20.0.0/16 via 10.0.0.1; 10.30.0.0/16 via 10.0.0.1') -and (& $script:VRoutes 'x') }
T 'VDate'              { -not (& $script:VDate '2027-01-31') -and (& $script:VDate '31-01-2027') }
T 'VCommunity public'  { [bool](& $script:VCommunity 'public') }
T 'VCommunity ok'      { -not (& $script:VCommunity 'Opskit_Ro-2026') }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('opskit-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    $env:OPSKIT_CONFIG = Join-Path $tmp 'site.conf'
    Set-Content -Path $env:OPSKIT_CONFIG -Value @('PRTG_IPS="1.2.3.4,5.6.7.8"  # komentar', 'VM_NAME_REGEX=^vm-[a-z]+$  # c')
    Import-OpsConfig
    T 'cfg quoted+comment' { (Get-OpsCfg 'PRTG_IPS') -eq '1.2.3.4,5.6.7.8' }
    T 'cfg unquoted'       { (Get-OpsCfg 'VM_NAME_REGEX') -eq '^vm-[a-z]+$' }
    Save-OpsCfg 'NEW_KEY' 'nilai baru'
    Save-OpsCfg 'PRTG_IPS' '9.9.9.9'
    $txt = Get-Content $env:OPSKIT_CONFIG -Raw
    T 'cfg save append'    { $txt -match 'NEW_KEY="nilai baru"' }
    T 'cfg save replace'   { ([regex]::Matches($txt, 'PRTG_IPS=')).Count -eq 1 -and $txt -match '9\.9\.9\.9' }

    Initialize-OpsReport (Join-Path $tmp 'rep')
    Set-OpsMeta 'Ticket Number' 'SRV-00001'
    Set-OpsMeta 'Customer Name' 'PT "Contoh" <Uji> & Co'
    $script:WO = @{ OS = 'Windows'; VCPU = '1'; MEM = '1'; DISKS = '1'; IP = '10.0.0.5/24'; GW = '10.0.0.1'; ROUTES = ''; HOSTNAME = $env:COMPUTERNAME }
    # Check read-only nyata di mesin ini: dipanggil langsung (tanpa UI).
    $script:Ck = New-Object System.Collections.ArrayList
    Test-CkSpec
    T 'Test-CkSpec menghasilkan baris'    { $script:Ck.Count -ge 4 }
    T 'evidence spesifikasi tertulis'     { Test-Path (Join-Path $tmp 'rep\evidence\01-spesifikasi-vm.txt') }
    $script:Ck = New-Object System.Collections.ArrayList
    Test-CkNaming
    T 'Test-CkNaming hostname cocok'      { ($script:Ck | Where-Object { $_[0] -eq 'OK' }).Count -ge 1 }
    $script:Ck = New-Object System.Collections.ArrayList
    Test-CkSnmpCommunity
    T 'Test-CkSnmpCommunity jalan'        { $script:Ck.Count -ge 1 }

    Add-OpsItem 'TV-02' 'Technical Verification' 'Spesifikasi <x>' 'FAIL' 'AUTO' "[FAIL] a`n[OK] b"
    Add-OpsItem 'TV-01' 'Technical Verification' 'Cluster' 'PASS' 'MANUAL' ''
    Update-OpsItem 'TV-01' 'PASS' 'ASSISTED' '[OK] Executor: ya'
    Complete-OpsReport
    $rep = Join-Path $tmp 'rep'
    T 'report.html ada'        { (Get-Item (Join-Path $rep 'report.html')).Length -gt 1000 }
    T 'html escaped'           { (Get-Content (Join-Path $rep 'report.html') -Raw) -match '&lt;Uji&gt; &amp; Co' }
    T 'summary checkbox'       { (Get-Content (Join-Path $rep 'summary.txt') -Raw) -match '\[x\] Cluster  \(PASS, ASSISTED\)' }
    $j = Get-Content (Join-Path $rep 'results.json') -Raw | ConvertFrom-Json
    T 'results.json valid'     { $j.items.Count -eq 2 -and $j.meta.'Ticket Number' -eq 'SRV-00001' }
    T 'zip ada'                { Test-Path ($rep + '.zip') }
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\OPSKIT_CONFIG -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:fails -gt 0) { Write-Host ("$script:fails test gagal"); exit 1 }
Write-Host 'Semua test lulus'
