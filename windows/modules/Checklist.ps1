# opskit - Operations Checklist (Windows).
# Memverifikasi VM baru sebelum Handover sesuai formulir Service Fulfillment
# Checklist. Hanya MEMERIKSA, tidak mengubah konfigurasi apa pun.

$script:SecTV = 'Technical Verification'
$script:SecMON = 'Monitoring Integration Readiness'
$script:SecDOC = 'Delivery & Documentation Verification'
$script:SnmpParam = 'HKLM:\SYSTEM\CurrentControlSet\Services\SNMP\Parameters'
$script:WO = @{}

function Get-OpsSnmpValues([string]$Sub) {
    $p = Join-Path $script:SnmpParam $Sub
    $res = @()
    if (Test-Path $p) {
        $key = Get-Item $p
        foreach ($n in $key.GetValueNames()) { $res += [pscustomobject]@{ Name = $n; Value = $key.GetValue($n) } }
    }
    return $res
}

# ------------------------------------------------------------------ TV-02 --
function Test-CkSpec {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $null = Invoke-OpsEvidence '01-spesifikasi-vm' 'Win32_OperatingSystem' { $os | Format-List Caption, Version, BuildNumber, OSArchitecture, InstallDate, LastBootUpTime }
    $null = Invoke-OpsEvidence '01-spesifikasi-vm' 'Win32_ComputerSystem' { $cs | Format-List Name, Domain, Manufacturer, Model, NumberOfProcessors, NumberOfLogicalProcessors, @{ n = 'TotalPhysicalMemoryGB'; e = { [Math]::Round($_.TotalPhysicalMemory / 1GB, 2) } } }
    $null = Invoke-OpsEvidence '01-spesifikasi-vm' 'Get-Disk' { Get-Disk | Format-Table Number, FriendlyName, @{ n = 'SizeGB'; e = { [Math]::Round($_.Size / 1GB) } }, PartitionStyle, OperationalStatus -AutoSize }
    $null = Invoke-OpsEvidence '01-spesifikasi-vm' 'Get-Volume' { Get-Volume | Where-Object DriveLetter | Format-Table DriveLetter, FileSystemLabel, FileSystem, @{ n = 'SizeGB'; e = { [Math]::Round($_.Size / 1GB, 1) } }, @{ n = 'FreeGB'; e = { [Math]::Round($_.SizeRemaining / 1GB, 1) } } -AutoSize }

    $want = $script:WO.OS.ToLower().Trim()
    if ($os.Caption.ToLower().Contains($want)) { Ck-Ok ('OS: WO "' + $script:WO.OS + '" | aktual "' + $os.Caption + '"') }
    else { Ck-Fail ('OS: WO "' + $script:WO.OS + '" | aktual "' + $os.Caption + '"') }

    $vcpu = [int]$cs.NumberOfLogicalProcessors
    if ($vcpu -eq [int]$script:WO.VCPU) { Ck-Ok ('vCPU: WO ' + $script:WO.VCPU + ' | aktual ' + $vcpu) }
    else { Ck-Fail ('vCPU: WO ' + $script:WO.VCPU + ' | aktual ' + $vcpu) }

    $mem = [Math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    $w = [double]$script:WO.MEM
    if ([Math]::Abs($mem - $w) -le ($w * 0.10 + 0.25)) { Ck-Ok ('Memory: WO ' + $w + ' GB | aktual ' + $mem + ' GiB') }
    else { Ck-Fail ('Memory: WO ' + $w + ' GB | aktual ' + $mem + ' GiB') }

    $actual = @(Get-CimInstance Win32_DiskDrive | Where-Object { $_.MediaType -match 'Fixed' -and $_.InterfaceType -ne 'USB' } |
        ForEach-Object { [int][Math]::Round($_.Size / 1GB) } | Sort-Object)
    $wo = @($script:WO.DISKS -split ',' | ForEach-Object { [int]$_ } | Sort-Object)
    $match = $actual.Count -eq $wo.Count
    if ($match) { for ($i = 0; $i -lt $wo.Count; $i++) { if ([Math]::Abs($actual[$i] - $wo[$i]) -gt 1) { $match = $false } } }
    $msg = 'Disk: WO ' + ($wo -join ',') + ' GB (' + $wo.Count + ' disk) | aktual ' + ($actual -join ',') + ' GB'
    if ($match) { Ck-Ok $msg } else { Ck-Fail $msg }
}

# ------------------------------------------------------------------ TV-03 --
function Test-CkNetwork {
    $null = Invoke-OpsEvidence '05-jaringan' 'ipconfig /all' { ipconfig.exe /all }
    $null = Invoke-OpsEvidence '05-jaringan' 'route print -4' { route.exe print -4 }
    $ip, $pfx = $script:WO.IP -split '/'
    $addr = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq $ip }
    if ($addr -and [int]$addr.PrefixLength -eq [int]$pfx) { Ck-Ok ('IP & subnet: ' + $script:WO.IP + ' terpasang di ' + $addr.InterfaceAlias) }
    elseif ($addr) { Ck-Fail ('IP ' + $ip + ' terpasang dengan prefix /' + $addr.PrefixLength + ', WO /' + $pfx) }
    else {
        $all = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object { $_.IPAddress + '/' + $_.PrefixLength }) -join ' '
        Ck-Fail ('IP & subnet: ' + $script:WO.IP + ' tidak ditemukan (' + $all + ')')
    }
    $gws = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object { $_.NextHop })
    if ($gws -contains $script:WO.GW) { Ck-Ok ('Gateway: default via ' + $script:WO.GW) }
    else { Ck-Fail ('Gateway: WO ' + $script:WO.GW + ' | aktual ' + ($gws -join ' ')) }
    if (-not $script:WO.ROUTES -or $script:WO.ROUTES -eq '-') { Ck-Info 'Static route: tidak ada di WO' }
    else {
        foreach ($r in ($script:WO.ROUTES -split ';')) {
            $r = $r.Trim(); $dest = ($r -split ' via ')[0]; $gw = ($r -split ' via ')[1]
            $hit = Get-NetRoute -DestinationPrefix $dest -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -eq $gw }
            if ($hit) { Ck-Ok ('Static route: ' + $dest + ' via ' + $gw) } else { Ck-Fail ('Static route: ' + $dest + ' via ' + $gw + ' tidak ditemukan') }
        }
    }
}

# ------------------------------------------------------------------ TV-05 --
function Test-CkPing {
    $targets = @($script:WO.PING_LOCAL)
    if ($script:WO.PING_SCOPE -eq 'both') { $targets += $script:WO.PING_INET }
    foreach ($t in $targets) {
        $null = Invoke-OpsEvidence '02-ping-inbound-outbound' ('ping -n 4 -w 2000 ' + $t) { ping.exe -n 4 -w 2000 $t }
        if ($script:EvOut -match 'TTL=') {
            $loss = [regex]::Match($script:EvOut, '\((\d+)% loss\)').Groups[1].Value
            Ck-Ok ('Ping outbound ke ' + $t + ': ' + $loss + '% loss')
        } else { Ck-Fail ('Ping outbound ke ' + $t + ' gagal') }
        $null = Invoke-OpsEvidence '02-ping-inbound-outbound' ('tracert -d -h 15 -w 1000 ' + $t) { tracert.exe -d -h 15 -w 1000 $t }
        Ck-Info ('Traceroute ke ' + $t + ' tercatat di Evidence')
    }
    $null = Invoke-OpsEvidence '02-ping-inbound-outbound' 'Firewall rule ICMPv4 Echo Request inbound' {
        Get-NetFirewallRule -Direction Inbound -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Echo Request' -and $_.DisplayName -match 'ICMPv4' } |
            Format-Table DisplayName, Enabled, Profile, Action -AutoSize
    }
    $echo = Get-NetFirewallRule -Direction Inbound -Enabled True -Action Allow -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Echo Request' -and $_.DisplayName -match 'ICMPv4' }
    if ($echo) { Ck-Ok 'Firewall mengizinkan ICMPv4 Echo Request inbound' }
    else { Ck-Warn 'Tidak ada rule firewall aktif untuk ICMPv4 Echo Request inbound; ping dari external bisa gagal' }
}

# ----------------------------------------------------------------- MON-01 --
function Test-CkSnmpService {
    $svc = Get-Service SNMP -ErrorAction SilentlyContinue
    if (-not $svc) { Ck-Fail 'Service SNMP tidak terpasang'; return }
    $null = Invoke-OpsEvidence '06-snmp' 'Get-Service SNMP' { Get-CimInstance Win32_Service -Filter "Name='SNMP'" | Format-List Name, DisplayName, State, StartMode }
    $null = Invoke-OpsEvidence '06-snmp' 'Get-NetUDPEndpoint -LocalPort 161' { Get-NetUDPEndpoint -LocalPort 161 -ErrorAction SilentlyContinue | Format-Table LocalAddress, LocalPort, OwningProcess -AutoSize }
    if ($svc.Status -eq 'Running') { Ck-Ok 'Service SNMP berjalan' } else { Ck-Fail ('Service SNMP status ' + $svc.Status) }
    $mode = (Get-CimInstance Win32_Service -Filter "Name='SNMP'").StartMode
    if ($mode -eq 'Auto') { Ck-Ok 'Service SNMP start otomatis' } else { Ck-Fail ('Startup type SNMP: ' + $mode) }
    if (Get-NetUDPEndpoint -LocalPort 161 -ErrorAction SilentlyContinue) { Ck-Ok 'Mendengarkan UDP 161' } else { Ck-Fail 'Tidak mendengarkan UDP 161' }
}

# ----------------------------------------------------------------- MON-02 --
function Test-CkSnmpAcl {
    $prtg = Split-OpsList $script:WO.PRTG
    $allowed = $prtg + @('localhost', '127.0.0.1')
    $pm = @(Get-OpsSnmpValues 'PermittedManagers')
    $comm = @(Get-OpsSnmpValues 'ValidCommunities')
    $null = Invoke-OpsEvidence '06-snmp' 'SNMP PermittedManagers & hak community (nama community disembunyikan)' {
        'PermittedManagers:'
        $pm | ForEach-Object { '  ' + $_.Value }
        'ValidCommunities:'
        $n = 0
        foreach ($c in $comm) {
            $n++
            $r = @{ 1 = 'NONE'; 2 = 'NOTIFY'; 4 = 'READ ONLY'; 8 = 'READ WRITE'; 16 = 'READ CREATE' }[[int]$c.Value]
            '  community #' + $n + ' : ' + $r
        }
    }
    if ($pm.Count -eq 0) { Ck-Fail 'PermittedManagers kosong: SNMP menerima request dari host mana pun' }
    else {
        foreach ($m in $pm) { if ($allowed -notcontains [string]$m.Value) { Ck-Fail ('Permitted manager di luar PRTG: ' + $m.Value) } }
        foreach ($p in $prtg) {
            if (@($pm | ForEach-Object { [string]$_.Value }) -contains $p) { Ck-Ok ('PRTG ' + $p + ' ada di PermittedManagers') }
            else { Ck-Fail ('PRTG ' + $p + ' tidak ada di PermittedManagers') }
        }
    }
    foreach ($c in $comm) { if ([int]$c.Value -ne 4) { Ck-Fail 'Ada community dengan hak selain READ ONLY' } }
    if ($comm.Count -gt 0 -and -not ($comm | Where-Object { [int]$_.Value -ne 4 })) { Ck-Ok 'Semua community READ ONLY' }

    $pf = Get-NetFirewallPortFilter -All -ErrorAction SilentlyContinue | Where-Object { $_.Protocol -eq 'UDP' -and @($_.LocalPort) -contains '161' }
    $rules = @($pf | Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' })
    $null = Invoke-OpsEvidence '06-snmp' 'Firewall rule inbound UDP 161' {
        foreach ($r in $rules) { $r.DisplayName + ' | profile ' + $r.Profile + ' | remote ' + ((($r | Get-NetFirewallAddressFilter).RemoteAddress) -join ',') }
    }
    foreach ($r in $rules) {
        $ra = @(($r | Get-NetFirewallAddressFilter).RemoteAddress)
        if ($ra -contains 'Any') { Ck-Warn ('Rule firewall "' + $r.DisplayName + '" membuka UDP 161 untuk semua IP (dibatasi oleh PermittedManagers)') }
    }
}

# ----------------------------------------------------------------- MON-03 --
function Test-CkSnmpCommunity {
    $comm = @(Get-OpsSnmpValues 'ValidCommunities')
    if ($comm.Count -eq 0) { Ck-Fail 'Tidak ada community terkonfigurasi'; return }
    if ($comm | Where-Object { $_.Name -ieq 'public' }) { Ck-Fail 'Community "public" aktif' }
    else { Ck-Ok ('Tidak ada community "public" (' + $comm.Count + ' community terkonfigurasi)') }
}

# ----------------------------------------------------------------- MON-04 --
function Test-CkSnmpWalk {
    $pm = @(Get-OpsSnmpValues 'PermittedManagers' | ForEach-Object { [string]$_.Value })
    $comm = @(Get-OpsSnmpValues 'ValidCommunities')
    if ($comm.Count -eq 0) { Ck-Fail 'Tidak ada community untuk diuji'; return }
    if ($pm.Count -gt 0 -and -not ($pm -contains 'localhost' -or $pm -contains '127.0.0.1')) {
        Ck-Warn 'localhost tidak ada di PermittedManagers; uji lokal tidak bisa. Uji dari sisi PRTG.'
        return 'PENDING'
    }
    try {
        $snmp = New-Object -ComObject olePrn.OleSNMP
        $snmp.Open('127.0.0.1', $comm[0].Name, 2, 3000)
        $descr = $snmp.Get('.1.3.6.1.2.1.1.1.0')
        $name = $snmp.Get('.1.3.6.1.2.1.1.5.0')
        $snmp.Close()
        Add-OpsEvidenceNote '06-snmp' ('SNMP GET v2c 127.0.0.1 (community disembunyikan): sysDescr="' + $descr + '" sysName="' + $name + '"')
        Ck-Ok ('SNMP GET berhasil: sysName=' + $name)
    } catch {
        Add-OpsEvidenceNote '06-snmp' ('SNMP GET v2c 127.0.0.1 gagal: ' + $_.Exception.Message)
        Ck-Fail ('SNMP GET lokal gagal: ' + $_.Exception.Message)
    }
}

# ----------------------------------------------------------------- DOC-01 --
function Test-CkNaming {
    $h = $env:COMPUTERNAME
    if ($h -ieq $script:WO.HOSTNAME) { Ck-Ok ('Hostname: WO ' + $script:WO.HOSTNAME + ' | aktual ' + $h) }
    else { Ck-Fail ('Hostname: WO ' + $script:WO.HOSTNAME + ' | aktual ' + $h) }
    $re = Get-OpsCfg 'VM_NAME_REGEX'
    if ($re) {
        if ($h -match $re) { Ck-Ok ('Hostname sesuai naming convention (' + $re + ')') }
        else { Ck-Fail ('Hostname tidak sesuai naming convention (' + $re + ')') }
    } else { Ck-Warn 'VM_NAME_REGEX belum diatur di site.conf; naming convention tidak dicek otomatis' }
}

# ----------------------------------------------------------------- DOC-02 --
function Test-CkLogin {
    $ts = 'HKLM:\System\CurrentControlSet\Control\Terminal Server'
    $deny = (Get-ItemProperty $ts -ErrorAction SilentlyContinue).fDenyTSConnections
    $rdp = Get-ItemProperty (Join-Path $ts 'WinStations\RDP-Tcp') -ErrorAction SilentlyContinue
    $port = 3389; if ($rdp.PortNumber) { $port = [int]$rdp.PortNumber }
    $null = Invoke-OpsEvidence '04-login-remote' 'Konfigurasi RDP' {
        'fDenyTSConnections : ' + $deny
        'PortNumber         : ' + $port
        'NLA (UserAuthentication): ' + $rdp.UserAuthentication
        Get-Service TermService | Format-List Name, Status, StartType
    }
    $null = Invoke-OpsEvidence '04-login-remote' ('Get-NetTCPConnection -LocalPort ' + $port + ' -State Listen') { Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Format-Table LocalAddress, LocalPort, State -AutoSize }
    $null = Invoke-OpsEvidence '04-login-remote' 'Logon RDP terakhir (Security 4624, LogonType 10)' {
        Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624 } -MaxEvents 500 -ErrorAction SilentlyContinue |
            Where-Object { $_.Properties[8].Value -eq 10 } | Select-Object -First 10 |
            Format-Table TimeCreated, @{ n = 'User'; e = { $_.Properties[5].Value } }, @{ n = 'IP'; e = { $_.Properties[18].Value } } -AutoSize
    }
    if ($deny -eq 0) { Ck-Ok 'Remote Desktop diaktifkan' } else { Ck-Fail 'Remote Desktop dinonaktifkan (fDenyTSConnections=1)' }
    if ((Get-Service TermService -ErrorAction SilentlyContinue).Status -eq 'Running') { Ck-Ok 'Service TermService berjalan' } else { Ck-Fail 'Service TermService tidak berjalan' }
    if (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) { Ck-Ok ('RDP mendengarkan TCP ' + $port) } else { Ck-Fail ('Tidak ada yang mendengarkan TCP ' + $port) }
}

# ======================================================== Alur interaktif
function Read-OpsChecklistInput {
    Write-OpsInfo 'Data tiket & Work Order. Nilai diketik sesuai WO, bukan disalin dari VM.'
    Set-OpsMeta 'Ticket Number' (Read-OpsText -Message 'Ticket Number' -Hint 'mis. SRV-12345' -Validate $script:VRequired)
    Set-OpsMeta 'WO Number' (Read-OpsText -Message 'WO Number' -Hint 'mis. WO.00/DTC/AAA/00/0000' -Validate $script:VRequired)
    Set-OpsMeta 'Customer Name' (Read-OpsText -Message 'Customer Name' -Validate $script:VRequired)
    Set-OpsMeta 'Cloud Operations Executor' (Read-OpsText -Message 'Cloud Operations Executor' -Default $env:USERNAME -Validate $script:VRequired)
    Set-OpsMeta 'Service Fulfillment Date' (Get-Date -Format 'yyyy-MM-dd')
    Set-OpsMeta 'Hostname' $env:COMPUTERNAME
    Set-OpsMeta 'Platform' ((Get-CimInstance Win32_OperatingSystem).Caption + ' (windows)')

    $w = $script:WO
    $w.HOSTNAME = Read-OpsText -Message 'Hostname sesuai WO' -Validate $script:VRequired
    $w.OS = Read-OpsText -Message 'OS sesuai WO' -Hint 'mis. Windows Server 2022' -Validate $script:VRequired
    $w.VCPU = Read-OpsText -Message 'vCPU sesuai WO' -Hint 'angka' -Validate $script:VInt
    $w.MEM = Read-OpsText -Message 'Memory (GB) sesuai WO' -Hint 'angka, mis. 8' -Validate $script:VNumber
    $w.DISKS = Read-OpsText -Message 'Ukuran disk (GB) sesuai WO' -Hint 'urutan bebas, pisah koma, mis. 80,100' -Validate $script:VDiskList
    $w.IP = Read-OpsText -Message 'IP address/prefix sesuai WO' -Hint 'mis. 10.10.10.5/24' -Validate $script:VIPv4Cidr
    $w.GW = Read-OpsText -Message 'Gateway sesuai WO' -Hint 'mis. 10.10.10.1' -Validate $script:VIPv4
    $w.ROUTES = Read-OpsText -Message 'Static route sesuai WO (opsional)' -Hint '<tujuan/prefix> via <gw>; ... atau Enter jika tidak ada' -Validate $script:VRoutes
    $w.END_DATE = Read-OpsText -Message 'Service End-Date sesuai WO' -Hint 'YYYY-MM-DD' -Validate $script:VDate
    Set-OpsMeta 'OS (WO)' $w.OS
    Set-OpsMeta 'Spesifikasi (WO)' ($w.VCPU + ' vCPU / ' + $w.MEM + ' GB RAM / disk ' + $w.DISKS + ' GB')
    $net = $w.IP + ' gw ' + $w.GW; if ($w.ROUTES) { $net += ' ; route: ' + $w.ROUTES }
    Set-OpsMeta 'Network (WO)' $net
    Set-OpsMeta 'Service End-Date' $w.END_DATE

    $w.PRTG = Read-OpsCfg -Key 'PRTG_IPS' -Message 'IP publik PRTG' -Hint 'pisah koma' -Validate $script:VIPv4List
    $w.PING_SCOPE = Read-OpsSelect 'Uji koneksi ke mana?' @((Opt 'both' 'Lokal dan Internet'), (Opt 'local' 'Lokal saja' 'VM tanpa akses internet')) 'both'
    $w.PING_LOCAL = Read-OpsText -Message 'Target ping lokal' -Default (Get-OpsCfg 'PING_LOCAL_TARGET' $w.GW) -Validate $script:VRequired
    if ($w.PING_SCOPE -eq 'both') { $w.PING_INET = Read-OpsText -Message 'Target ping internet' -Default (Get-OpsCfg 'PING_INTERNET_TARGET' '8.8.8.8') -Validate $script:VRequired }
}

function Invoke-OpsChecklist {
    Write-OpsIntro 'Operations Checklist - Windows'
    $script:Meta = [ordered]@{}
    $script:Items = New-Object System.Collections.ArrayList
    $script:WO = @{}
    Read-OpsChecklistInput

    $ticket = ($script:Meta['Ticket Number'] -replace '[^A-Za-z0-9._-]', '_')
    $dir = Join-Path $env:USERPROFILE ('opskit-reports\' + $ticket + '_' + $env:COMPUTERNAME + '_' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Initialize-OpsReport $dir
    Write-OpsAudit ('checklist start ticket=' + $script:Meta['Ticket Number'] + ' wo=' + $script:Meta['WO Number'])

    Write-OpsStep $script:SecTV
    Read-OpsManual 'TV-01' $script:SecTV 'VM sudah terprovisioning di Cluster dan Datacenter yang tepat' 'Cek di portal IaaS / vCenter.'
    $null = Invoke-OpsCheck 'TV-02' $script:SecTV 'Spesifikasi VM sesuai WO (OS, vCPU, Memory, Disk)' { Test-CkSpec }
    $null = Invoke-OpsCheck 'TV-03' $script:SecTV 'Network IaaS sesuai WO (IP, Subnet, Gateway, Static Route)' { Test-CkNetwork }
    Read-OpsManual 'TV-04' $script:SecTV 'Security Group pada portal DCloud sesuai WO (if any)'
    $null = Invoke-OpsCheck 'TV-05' $script:SecTV 'Uji koneksi ping & traceroute ke Lokal dan/atau Internet' { Test-CkPing }
    Read-OpsAssist 'TV-05' 'Ping inbound dari external ke VM berhasil?'
    Write-OpsInfo ('Service End-Date WO: ' + $script:WO.END_DATE + '. Ambil capture-nya dari portal DCloud.')
    Read-OpsManual 'TV-06' $script:SecTV ('Service End-Date sudah dikonfigurasi sesuai WO (' + $script:WO.END_DATE + ')')

    Write-OpsStep $script:SecMON
    $null = Invoke-OpsCheck 'MON-01' $script:SecMON 'Konfigurasi service SNMP pada OS VM' { Test-CkSnmpService }
    $null = Invoke-OpsCheck 'MON-02' $script:SecMON 'Allow SNMP read-only hanya dari IP Public PRTG' { Test-CkSnmpAcl }
    $null = Invoke-OpsCheck 'MON-03' $script:SecMON 'Tidak ada community "public" yang aktif' { Test-CkSnmpCommunity }
    $st = Invoke-OpsCheck 'MON-04' $script:SecMON 'Uji SNMP walk/test (service SNMP berjalan)' { Test-CkSnmpWalk }
    if ($st -eq 'PENDING') { Read-OpsAssist 'MON-04' 'Uji SNMP dari sisi PRTG berhasil?' }

    Write-OpsStep $script:SecDOC
    $null = Invoke-OpsCheck 'DOC-01' $script:SecDOC 'Naming convention standar VM sesuai ketentuan internal' { Test-CkNaming }
    $null = Invoke-OpsCheck 'DOC-02' $script:SecDOC 'Uji credential Portal/VM, login berhasil (Console Portal/RDP)' { Test-CkLogin }
    Read-OpsAssist 'DOC-02' 'Login dengan credential Customer via RDP & console portal berhasil?'
    Read-OpsManual 'DOC-03' $script:SecDOC 'Lampirkan Service Delivery Information Work Order pada tiket internal'
    Read-OpsManual 'DOC-04' $script:SecDOC 'Lampirkan share-link Operations Checklist pada tiket internal'
    Read-OpsManual 'DOC-05' $script:SecDOC 'Kirim informasi credential ke PIC Customer (direct-email / Requestor sesuai WO)'
    Read-OpsManual 'DOC-06' $script:SecDOC 'Perbarui customer record jika ada penambahan/perubahan data customer'

    Start-OpsRunning 'Menyusun laporan & Evidence'
    Complete-OpsReport
    Stop-OpsRunning 'Laporan & Evidence disusun'
    $c = Get-OpsCounts
    Write-OpsAudit ('checklist done ticket=' + $script:Meta['Ticket Number'] + (' pass={0} fail={1} pending={2} skipped={3}' -f $c.PASS, $c.FAIL, $c.PENDING, $c.SKIPPED))
    Write-OpsNote 'Hasil Operations Checklist' @(
        ('PASS {0}  |  FAIL {1}  |  PENDING {2}  |  SKIPPED {3}' -f $c.PASS, $c.FAIL, $c.PENDING, $c.SKIPPED),
        '',
        ('Laporan : ' + $dir + '\report.html'),
        ('Ringkas : ' + $dir + '\summary.txt'),
        ('Evidence: ' + $dir + '\evidence\'),
        ('Arsip   : ' + $dir + '.zip')
    )
    if (Read-OpsConfirm 'Buka laporan di browser sekarang?' $false) { Start-Process (Join-Path $dir 'report.html') }
    if ($c.FAIL -gt 0) { Write-OpsOutro ('Ada ' + $c.FAIL + ' item FAIL. Perbaiki lalu jalankan ulang checklist.') Yellow }
    else { Write-OpsOutro 'Checklist selesai.' Green }
}
