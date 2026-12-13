# opskit - setup SNMP (Windows) untuk integrasi monitoring PRTG.
# Layanan SNMP bawaan Windows hanya mendukung v1/v2c, sehingga standar untuk
# Windows adalah SNMPv2c dengan community non-"public", READ ONLY, dan
# PermittedManagers hanya IP PRTG (lihat docs/adr/0005).

$script:VCommunity = {
    param($v)
    if ($v.Length -lt 8) { 'Minimal 8 karakter' }
    elseif ($v -notmatch '^[A-Za-z0-9._-]+$') { 'Hanya huruf, angka, titik, garis bawah, dan strip' }
    elseif ($v -ieq 'public' -or $v -ieq 'private') { 'Community public/private tidak diizinkan' }
}

function Install-OpsSnmpFeature {
    if (Get-Command Install-WindowsFeature -ErrorAction SilentlyContinue) {
        $r = Install-WindowsFeature SNMP-Service -IncludeManagementTools -ErrorAction Stop
        return [bool]$r.Success
    }
    $cap = Get-WindowsCapability -Online -Name 'SNMP.Client*' | Select-Object -First 1
    if ($cap -and $cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop | Out-Null }
    return [bool](Get-Service SNMP -ErrorAction SilentlyContinue)
}

function Set-OpsRegValues([string]$Path, [hashtable]$Values, [string]$Type) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    $key = Get-Item $Path
    foreach ($n in $key.GetValueNames()) { Remove-ItemProperty -Path $Path -Name $n -ErrorAction SilentlyContinue }
    foreach ($k in $Values.Keys) { New-ItemProperty -Path $Path -Name $k -Value $Values[$k] -PropertyType $Type -Force | Out-Null }
}

function Invoke-OpsSnmp {
    Write-OpsIntro 'SNMP setup - Windows (SNMPv2c)'
    Write-OpsInfo "Layanan SNMP Windows tidak mendukung SNMPv3.`nStandar Windows: SNMPv2c, community non-public, READ ONLY, hanya dari IP PRTG."
    $param = 'HKLM:\SYSTEM\CurrentControlSet\Services\SNMP\Parameters'

    while ($true) {
        $comm = Read-OpsPassword 'Community string' $script:VCommunity
        $comm2 = Read-OpsPassword 'Ulangi community string' $script:VSecretRequired
        if ($comm -ceq $comm2) { break }
        Write-OpsWarn 'Community tidak sama, ulangi.'
    }
    $comm2 = $null
    $prtg = Split-OpsList (Read-OpsCfg -Key 'PRTG_IPS' -Message 'IP publik PRTG' -Hint 'pisah koma' -Validate $script:VIPv4List)
    $allowLocal = Read-OpsConfirm 'Izinkan juga localhost? (dibutuhkan untuk uji SNMP lokal di Operations Checklist)' $true
    $loc = Read-OpsCfg -Key 'SNMP_SYSLOCATION' -Message 'sysLocation' -Hint 'mis. Datacenter A, Jakarta' -Validate $script:VRequired
    $contact = Read-OpsCfg -Key 'SNMP_SYSCONTACT' -Message 'sysContact' -Hint 'mis. tim-noc@perusahaan' -Validate $script:VRequired

    $managers = @($prtg); if ($allowLocal) { $managers += 'localhost' }
    $installed = [bool](Get-Service SNMP -ErrorAction SilentlyContinue)
    $plan = @()
    if (-not $installed) { $plan += '1. Pasang fitur SNMP Service' } else { $plan += '1. Fitur SNMP Service sudah terpasang' }
    $plan += '2. Backup registry SNMP ke %ProgramData%\opskit\backup'
    $plan += '3. Ganti semua community dengan 1 community READ ONLY'
    $plan += ('4. PermittedManagers: ' + ($managers -join ', '))
    $plan += '5. Firewall: rule "opskit SNMP from PRTG" (UDP 161 dari IP PRTG)'
    $plan += '6. Service SNMP start otomatis & restart, lalu uji lokal'
    Write-OpsNote 'Rencana perubahan' $plan
    if (-not (Read-OpsConfirm 'Lanjutkan?' $true)) { Write-OpsOutro 'Dibatalkan, tidak ada perubahan.'; return }
    Write-OpsAudit ('snmp setup start prtg=' + ($prtg -join ',') + ' localhost=' + $allowLocal)

    if (-not $installed) {
        Start-OpsRunning 'Memasang fitur SNMP Service'
        try { $ok = Install-OpsSnmpFeature } catch { $ok = $false; $why = $_.Exception.Message }
        Stop-OpsRunning 'Memasang fitur SNMP Service' $ok
        if (-not $ok) { Write-OpsError ("Gagal memasang SNMP Service. $why`nServer offline mungkin butuh sumber Features on Demand."); return }
    }

    Initialize-OpsDataDir
    $bk = Join-Path $script:OpsDataDir 'backup'
    if (-not (Test-Path $bk)) { New-Item -ItemType Directory -Path $bk -Force | Out-Null }
    $bkFile = Join-Path $bk ('snmp-parameters-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
    & reg.exe export 'HKLM\SYSTEM\CurrentControlSet\Services\SNMP\Parameters' $bkFile /y | Out-Null
    Write-OpsStep ('Backup registry: ' + $bkFile)

    Set-OpsRegValues (Join-Path $param 'ValidCommunities') @{ $comm = 4 } 'DWord'
    $comm = $null
    $pmVals = @{}; $i = 1
    foreach ($m in $managers) { $pmVals[[string]$i] = $m; $i++ }
    Set-OpsRegValues (Join-Path $param 'PermittedManagers') $pmVals 'String'
    $rfc = Join-Path $param 'RFC1156Agent'
    if (-not (Test-Path $rfc)) { New-Item -Path $rfc -Force | Out-Null }
    New-ItemProperty -Path $rfc -Name sysContact -Value $contact -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $rfc -Name sysLocation -Value $loc -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $rfc -Name sysServices -Value 76 -PropertyType DWord -Force | Out-Null
    Write-OpsStep 'Community, PermittedManagers, sysContact & sysLocation diterapkan'

    $rule = Get-NetFirewallRule -Name 'opskit-snmp-prtg' -ErrorAction SilentlyContinue
    if ($rule) { Set-NetFirewallRule -Name 'opskit-snmp-prtg' -RemoteAddress $prtg -Enabled True }
    else { New-NetFirewallRule -Name 'opskit-snmp-prtg' -DisplayName 'opskit SNMP from PRTG' -Direction Inbound -Protocol UDP -LocalPort 161 -RemoteAddress $prtg -Action Allow -Profile Any | Out-Null }
    Write-OpsStep ('Firewall: UDP 161 diizinkan dari ' + ($prtg -join ', '))
    $builtin = @(Get-NetFirewallRule -DisplayGroup 'SNMP Service' -Direction Inbound -Enabled True -ErrorAction SilentlyContinue)
    if ($builtin.Count -gt 0) {
        if (Read-OpsConfirm ('Nonaktifkan ' + $builtin.Count + ' rule bawaan "SNMP Service" yang lebih longgar?') $true) {
            $builtin | Disable-NetFirewallRule
            Write-OpsStep 'Rule firewall bawaan SNMP dinonaktifkan'
        }
    }

    Start-OpsRunning 'Restart service SNMP'
    try { Set-Service SNMP -StartupType Automatic; Restart-Service SNMP -Force -ErrorAction Stop; $ok = $true } catch { $ok = $false; $why = $_.Exception.Message }
    Stop-OpsRunning 'Restart service SNMP' $ok
    if (-not $ok) { Write-OpsError ('Service SNMP gagal start: ' + $why); return }

    if ($allowLocal) {
        Start-Sleep -Seconds 2
        try {
            $c = (Get-Item (Join-Path $param 'ValidCommunities')).GetValueNames()[0]
            $snmp = New-Object -ComObject olePrn.OleSNMP
            $snmp.Open('127.0.0.1', $c, 2, 3000)
            $name = $snmp.Get('.1.3.6.1.2.1.1.5.0')
            $snmp.Close()
            Write-OpsSuccess ('Uji SNMP GET lokal berhasil: sysName=' + $name)
            Write-OpsAudit 'snmp setup done selftest=ok'
        } catch {
            Write-OpsWarn ('Uji SNMP GET lokal gagal: ' + $_.Exception.Message)
            Write-OpsAudit 'snmp setup done selftest=fail'
        }
    } else { Write-OpsAudit 'snmp setup done selftest=skipped' }
    Write-OpsOutro 'SNMP siap. Jalankan Operations Checklist untuk verifikasi.' Green
}
