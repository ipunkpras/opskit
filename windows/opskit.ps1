<#
.SYNOPSIS
    opskit - toolkit interaktif cloud operations (Windows).
.DESCRIPTION
    Jalankan dari PowerShell (Run as Administrator):
      powershell -ExecutionPolicy Bypass -File .\windows\opskit.ps1 [checklist|snmp|acronis]
.NOTES
    Kompatibel Windows PowerShell 5.1 (Windows Server 2016+).
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('', 'checklist', 'snmp', 'acronis')]
    [string]$Module = '',
    [switch]$Version
)

$ErrorActionPreference = 'Continue'
$script:OpsRoot = Split-Path -Parent $PSScriptRoot

. (Join-Path $PSScriptRoot 'lib\UI.ps1')
. (Join-Path $PSScriptRoot 'lib\Core.ps1')
. (Join-Path $PSScriptRoot 'lib\Report.ps1')
. (Join-Path $PSScriptRoot 'modules\Checklist.ps1')
. (Join-Path $PSScriptRoot 'modules\Snmp.ps1')
. (Join-Path $PSScriptRoot 'modules\Acronis.ps1')

if ($Version) { 'opskit ' + $script:OpsVersion; exit 0 }

Initialize-OpsUI
if (-not (Test-OpsInteractive)) {
    Write-Host 'opskit: mode interaktif memerlukan console PowerShell (bukan ISE / input redirect).' -ForegroundColor Red
    exit 2
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Host 'opskit membutuhkan PowerShell 5.1 atau lebih baru.' -ForegroundColor Red
    exit 1
}
if (-not (Test-OpsAdmin)) {
    Write-Host 'opskit perlu hak Administrator. Buka PowerShell dengan "Run as Administrator".' -ForegroundColor Red
    exit 1
}

Initialize-OpsDataDir
Import-OpsConfig
$prevCtrlC = [Console]::TreatControlCAsInput
[Console]::TreatControlCAsInput = $true
try {
    Write-OpsBanner 'Toolkit Cloud Operations'
    $os = (Get-CimInstance Win32_OperatingSystem).Caption
    switch ($Module) {
        'checklist' { Invoke-OpsChecklist; exit 0 }
        'snmp' { Invoke-OpsSnmp; exit 0 }
        'acronis' { Invoke-OpsAcronis; exit 0 }
    }
    Write-OpsIntro ($env:USERNAME + '@' + $env:COMPUTERNAME + ' - ' + $os + ' (windows)')
    while ($true) {
        $choice = Read-OpsSelect 'Apa yang ingin dikerjakan?' @(
            (Opt 'checklist' 'Operations Checklist' 'verifikasi VM sebelum Handover'),
            (Opt 'snmp' 'SNMP setup' 'SNMPv2c untuk PRTG'),
            (Opt 'acronis' 'Acronis agent' 'status, install, uninstall'),
            (Opt 'exit' 'Keluar')
        ) 'checklist'
        if ($choice -eq 'exit') { break }
        switch ($choice) {
            'checklist' { Invoke-OpsChecklist }
            'snmp' { Invoke-OpsSnmp }
            'acronis' { Invoke-OpsAcronis }
        }
        Wait-OpsAnyKey
        Write-OpsIntro 'Menu utama'
    }
    Write-OpsOutro 'Sampai jumpa.'
} finally {
    [Console]::TreatControlCAsInput = $prevCtrlC
    try { [Console]::CursorVisible = $true } catch { }
}
