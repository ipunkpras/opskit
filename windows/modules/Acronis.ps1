# opskit - Acronis Cyber Protect agent (Windows).
#  - idempoten: cek agent terpasang sebelum install
#  - tanda tangan digital installer diverifikasi (Authenticode, penerbit Acronis)
#  - token diminta tersembunyi dan tidak dicatat ke log
#  - TLS diverifikasi (tanpa melewati validasi sertifikat)

$script:AcrWork = Join-Path $env:ProgramData 'opskit\acronis'

function Get-OpsAcronisProduct {
    $paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    return @(Get-ItemProperty $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Acronis|Cyber Protect' -and $_.DisplayName -match 'Agent|Cyber Protect' -and $_.UninstallString })
}

function Test-OpsAcronisInstalled { return [bool](Get-Service MMS -ErrorAction SilentlyContinue) -or ((Get-OpsAcronisProduct).Count -gt 0) }

function Show-OpsAcronisStatus {
    $lines = @()
    $svcs = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Acronis|Cyber Protect' } | Sort-Object Name)
    if ($svcs.Count -eq 0) { $lines += 'Tidak ada service Acronis.' }
    foreach ($s in $svcs) { $lines += ('{0,-26} {1,-40} {2}' -f $s.Name, $s.DisplayName, $s.Status) }
    $lines += ''
    $p = Get-OpsAcronisProduct | Select-Object -First 1
    if ($p) { $lines += ('Produk : ' + $p.DisplayName); $lines += ('Versi  : ' + $p.DisplayVersion) }
    else { $lines += 'Produk : tidak terpasang' }
    Write-OpsNote 'Status Acronis agent' $lines
}

function Get-OpsWeb([string]$Url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    return (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30).Content
}

function Get-OpsContentLength([string]$Url) {
    try {
        $req = [Net.WebRequest]::Create($Url); $req.Method = 'HEAD'; $req.Timeout = 20000
        $resp = $req.GetResponse(); $len = $resp.ContentLength; $resp.Close(); return [long]$len
    } catch { return [long]0 }
}

function Save-OpsDownload([string]$Url, [string]$Dest) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $expected = Get-OpsContentLength $Url
    if ((Test-Path $Dest) -and $expected -gt 0 -and (Get-Item $Dest).Length -eq $expected) { Write-OpsStep 'Installer sudah ada di cache, download dilewati'; return $true }
    $tmp = $Dest + '.tmp'
    if (Test-Path $tmp) { Remove-Item $tmp -Force }
    $wc = New-Object Net.WebClient
    $task = $wc.DownloadFileTaskAsync($Url, $tmp)
    $sec = Wait-OpsProcess -Message ('Mengunduh ' + (Split-Path $Dest -Leaf)) -Until { $task.IsCompleted } -Status {
        $got = 0; if (Test-Path $tmp) { $got = (Get-Item $tmp).Length }
        if ($expected -gt 0) { '{0}% | {1:N0} / {2:N0} MB' -f [int]($got * 100 / $expected), ($got / 1MB), ($expected / 1MB) } else { '{0:N0} MB' -f ($got / 1MB) }
    }
    if ($task.IsFaulted) { Write-OpsError ('Download gagal: ' + $task.Exception.InnerException.Message); return $false }
    if ($expected -gt 0 -and (Get-Item $tmp).Length -ne $expected) { Write-OpsError 'Download tidak lengkap (ukuran tidak cocok)'; Remove-Item $tmp -Force; return $false }
    Move-Item $tmp $Dest -Force
    W ($S.Submit + '  ') Green -NoNewline; W ('Download selesai ') -NoNewline; W ([string]$sec + 's') DarkGray
    return $true
}

function Install-OpsAcronis {
    if (Test-OpsAcronisInstalled) {
        Show-OpsAcronisStatus
        if (-not (Read-OpsConfirm 'Agent sudah terpasang. Install ulang?' $false)) { Write-OpsOutro 'Tidak ada perubahan.'; return }
    }
    if (-not (Test-Path $script:AcrWork)) { Initialize-OpsDataDir; New-Item -ItemType Directory -Path $script:AcrWork -Force | Out-Null }

    $src = Read-OpsSelect 'Sumber installer' @((Opt 'portal' 'Unduh dari portal Acronis'), (Opt 'file' 'File installer lokal' 'sudah diunduh ke VM')) 'portal'
    if ($src -eq 'file') {
        $exe = Read-OpsText -Message 'Path file installer (.exe)' -Validate { param($v) if (-not (Test-Path $v -PathType Leaf)) { 'File tidak ditemukan' } elseif ($v -notmatch '\.exe$') { 'Harus file .exe' } }
    } else {
        $base = (Read-OpsCfg -Key 'ACRONIS_DOWNLOAD_BASE' -Message 'URL download portal Acronis' -Hint 'mis. https://portal.example.com/download/u/baas/4.0' -Validate $script:VRequired).TrimEnd('/')
        Start-OpsRunning 'Mengambil daftar versi dari portal'
        try { $page = Get-OpsWeb ($base + '/'); $ok = $true } catch { $ok = $false; $why = $_.Exception.Message }
        Stop-OpsRunning 'Mengambil daftar versi dari portal' $ok
        if (-not $ok) { Write-OpsError ('Portal tidak bisa diakses: ' + $why); return }
        $vers = @([regex]::Matches($page, 'href="(\d+\.\d+\.\d+)/"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique { [version]$_ } -Descending)
        if ($vers.Count -eq 0) { Write-OpsError 'Tidak ada versi ditemukan'; return }
        $opts = @(); $first = $true
        foreach ($v in $vers) { if ($first) { $opts += (Opt $v $v 'terbaru'); $first = $false } else { $opts += (Opt $v $v) } }
        $ver = Read-OpsSelect 'Versi agent' $opts $vers[0]

        Start-OpsRunning 'Memindai file installer'
        try { $page = Get-OpsWeb ($base + '/' + $ver + '/'); $ok = $true } catch { $ok = $false; $why = $_.Exception.Message }
        Stop-OpsRunning 'Memindai file installer' $ok
        if (-not $ok) { Write-OpsError $why; return }
        $exes = @([regex]::Matches($page, 'href="([^"]+\.exe)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -match 'Windows' } | Sort-Object -Unique)
        if ($exes.Count -eq 0) { Write-OpsError ('Tidak ada installer Windows (.exe) di ' + $base + '/' + $ver + '/'); return }
        $x64 = @($exes | Where-Object { $_ -match 'x64|64' })
        if ($x64.Count -eq 1) { $name = $x64[0]; Write-OpsStep ('Installer: ' + $name) }
        else { $name = Read-OpsSelect 'Pilih installer' @($exes | ForEach-Object { Opt $_ $_ }) $exes[0] }
        $exe = Join-Path $script:AcrWork $name
        if (-not (Save-OpsDownload ($base + '/' + $ver + '/' + $name) $exe)) { return }
    }

    $sig = Get-AuthenticodeSignature $exe
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Acronis') {
        Write-OpsError ('Tanda tangan installer tidak valid (' + $sig.Status + ', ' + $sig.SignerCertificate.Subject + '). Instalasi dibatalkan.')
        return
    }
    Write-OpsStep ('Tanda tangan valid: ' + ($sig.SignerCertificate.Subject -replace '^CN=([^,]+).*$', '$1'))

    Write-OpsInfo 'Token registrasi dibuat di console portal Acronis (Add device > Registration token).'
    $token = Read-OpsPassword 'Registration token' $script:VSecretRequired
    $rain = Get-OpsCfg 'ACRONIS_REG_ADDRESS'
    $show = 'server bawaan installer'; if ($rain) { $show = $rain }
    Write-OpsNote 'Rencana instalasi' @(('Installer : ' + (Split-Path $exe -Leaf)), ('Registrasi: ' + $show), 'Mode      : unattended (--quiet)')
    if (-not (Read-OpsConfirm 'Mulai instalasi?' $true)) { $token = $null; Write-OpsOutro 'Dibatalkan.'; return }
    Write-OpsAudit ('acronis install start installer=' + (Split-Path $exe -Leaf))

    $argList = @('--quiet', '--registration=by-token', ('--reg-token=' + $token))
    if ($rain) { $argList += ('--reg-address=' + $rain) }
    $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru -WindowStyle Hidden
    $null = $p.Handle
    $argList = $null; $token = $null
    $sec = Wait-OpsProcess -Message 'Menginstal Acronis agent' -Process $p
    $p.WaitForExit()
    $rc = $p.ExitCode
    if ($rc -ne 0 -and $rc -ne 3010) {
        Write-OpsAudit ('acronis install fail rc=' + $rc)
        Write-OpsError ('Installer gagal (exit ' + $rc + '). Log vendor: %ProgramData%\Acronis\InstallationLogs')
        Write-OpsOutro 'Instalasi gagal.' Red
        return
    }
    W ($S.Submit + '  ') Green -NoNewline; W 'Installer selesai ' -NoNewline; W ([string]$sec + 's') DarkGray
    if ($rc -eq 3010) { Write-OpsWarn 'Installer meminta reboot (exit 3010).' }
    $null = Wait-OpsProcess -Message 'Menunggu service MMS berjalan' -Until {
        $s = Get-Service MMS -ErrorAction SilentlyContinue
        ($s -and $s.Status -eq 'Running') -or ((Get-Date) - $p.ExitTime).TotalSeconds -gt 60
    }
    Show-OpsAcronisStatus
    Write-OpsAudit 'acronis install ok'
    if ($src -eq 'portal' -and (Read-OpsConfirm 'Hapus file installer dari cache?' $true)) { Remove-Item $exe -Force -ErrorAction SilentlyContinue }
    Write-OpsOutro 'Agent terpasang. Pastikan device muncul di console portal Acronis.' Green
}

function Uninstall-OpsAcronis {
    $prod = Get-OpsAcronisProduct | Select-Object -First 1
    if (-not $prod) { Write-OpsError 'Produk Acronis tidak ditemukan di daftar aplikasi terpasang.'; return }
    Show-OpsAcronisStatus
    Write-OpsWarn 'Agent Acronis akan dihapus dari VM ini. Backup terjadwal untuk VM ini akan berhenti.'
    if (-not (Read-OpsConfirm 'Lanjutkan uninstall?' $false)) { Write-OpsOutro 'Dibatalkan.'; return }
    $c = Read-OpsText -Message 'Ketik UNINSTALL untuk konfirmasi' -Hint 'huruf besar'
    if ($c -cne 'UNINSTALL') { Write-OpsOutro 'Konfirmasi tidak cocok. Dibatalkan.'; return }
    Write-OpsAudit ('acronis uninstall start product=' + $prod.DisplayName)
    if ($prod.UninstallString -match '\{[0-9A-Fa-f-]{36}\}') {
        $p = Start-Process msiexec.exe -ArgumentList @('/x', $Matches[0], '/qn', 'REBOOT=ReallySuppress') -PassThru -WindowStyle Hidden
    } elseif ($prod.QuietUninstallString) {
        $p = Start-Process cmd.exe -ArgumentList @('/c', $prod.QuietUninstallString) -PassThru -WindowStyle Hidden
    } else {
        Write-OpsError ('Tidak ada perintah uninstall senyap. Jalankan manual: ' + $prod.UninstallString); return
    }
    $null = $p.Handle
    $null = Wait-OpsProcess -Message 'Uninstall agent' -Process $p
    $p.WaitForExit()
    Write-OpsAudit ('acronis uninstall rc=' + $p.ExitCode)
    if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010) { Write-OpsOutro 'Agent dihapus.' Green }
    else { Write-OpsOutro ('Uninstall gagal (exit ' + $p.ExitCode + ').') Red }
}

function Invoke-OpsAcronis {
    Write-OpsIntro 'Acronis agent - Windows'
    $a = Read-OpsSelect 'Aksi' @((Opt 'status' 'Status agent'), (Opt 'install' 'Install / registrasi agent'), (Opt 'uninstall' 'Uninstall agent'), (Opt 'back' 'Kembali')) 'status'
    switch ($a) {
        'status' { Show-OpsAcronisStatus; Write-OpsOutro 'Selesai.' }
        'install' { Install-OpsAcronis }
        'uninstall' { Uninstall-OpsAcronis }
    }
}
