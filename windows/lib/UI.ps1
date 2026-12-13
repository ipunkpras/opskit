# opskit - prompt interaktif bergaya Clack untuk Windows PowerShell 5.1.
# File ini sengaja hanya berisi karakter ASCII; simbol dibuat dari kode
# karakter agar aman dibaca PowerShell 5.1 tanpa BOM.
#
# API:
#   Write-OpsBanner, Write-OpsIntro, Write-OpsOutro
#   Write-OpsInfo/Success/Warn/Error/Step/Line, Write-OpsNote
#   Read-OpsText, Read-OpsPassword, Read-OpsSelect, Read-OpsConfirm
#   Wait-OpsProcess (spinner untuk proses), Start-OpsRunning/Stop-OpsRunning

function C([int]$code) { return [string][char]$code }

function Initialize-OpsUI {
    $g = $env:OPSKIT_GLYPHS
    if (-not $g) {
        if ($env:WT_SESSION -or $env:TERM_PROGRAM) { $g = 'unicode' } else { $g = 'safe' }
    }
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }
    $s = @{}
    switch ($g) {
        'ascii' {
            $s.Start = 'T'; $s.Bar = '|'; $s.End = '-'; $s.Active = '*'; $s.Submit = 'o'; $s.Cancel = 'x'
            $s.Warn = '!'; $s.Info = 'i'; $s.Ok = '+'; $s.Err = 'x'; $s.On = '>'; $s.Off = ' '
            $s.H = '-'; $s.TR = '+'; $s.BR = '+'; $s.Connect = '+'; $s.Mask = '*'
            $s.Frames = @('-', '\', '|', '/')
        }
        'unicode' {
            $s.Start = C 0x250C; $s.Bar = C 0x2502; $s.End = C 0x2514; $s.Active = C 0x25C6; $s.Submit = C 0x25C7
            $s.Cancel = C 0x25A0; $s.Warn = C 0x25B2; $s.Info = C 0x25CF; $s.Ok = C 0x25C6; $s.Err = C 0x25A0
            $s.On = C 0x25CF; $s.Off = C 0x25CB; $s.H = C 0x2500; $s.TR = C 0x256E; $s.BR = C 0x256F
            $s.Connect = C 0x251C; $s.Mask = C 0x25AA
            $s.Frames = @((C 0x25D2), (C 0x25D0), (C 0x25D3), (C 0x25D1))
        }
        default {
            # 'safe': hanya glyph WGL4 yang tersedia di font console bawaan (Consolas/Lucida).
            $s.Start = C 0x250C; $s.Bar = C 0x2502; $s.End = C 0x2514; $s.Active = C 0x2666; $s.Submit = C 0x25CA
            $s.Cancel = C 0x25A0; $s.Warn = C 0x25B2; $s.Info = C 0x25CF; $s.Ok = C 0x2666; $s.Err = C 0x25A0
            $s.On = C 0x25CF; $s.Off = C 0x25CB; $s.H = C 0x2500; $s.TR = C 0x2510; $s.BR = C 0x2518
            $s.Connect = C 0x251C; $s.Mask = C 0x2022
            $s.Frames = @('-', '\', '|', '/')
        }
    }
    $script:S = $s
}

function Test-OpsInteractive {
    if ($Host.Name -ne 'ConsoleHost') { return $false }
    try { $null = [Console]::KeyAvailable; return -not [Console]::IsInputRedirected } catch { return $false }
}

function W([string]$Text, [string]$Color = '', [switch]$NoNewline) {
    if ($Color) { Write-Host $Text -ForegroundColor $Color -NoNewline:$NoNewline }
    else { Write-Host $Text -NoNewline:$NoNewline }
}

function Write-OpsBar { W $S.Bar DarkGray }

function Write-OpsBanner([string]$Subtitle) {
    W ''
    W '  ' -NoNewline
    Write-Host ' opskit ' -ForegroundColor Black -BackgroundColor Cyan -NoNewline
    W (' v' + $script:OpsVersion + '  ') Cyan -NoNewline
    W $Subtitle DarkGray
    W ''
}

function Write-OpsIntro([string]$Title) {
    W ($S.Start + '  ') DarkGray -NoNewline
    Write-Host (' ' + $Title + ' ') -ForegroundColor Black -BackgroundColor Gray
}

function Write-OpsOutro([string]$Message, [string]$Color = '') {
    Write-OpsBar
    W ($S.End + '  ') DarkGray -NoNewline
    W $Message $Color
    W ''
}

function Write-OpsBlock([string]$Sym, [string]$SymColor, [string]$Message, [string]$TextColor = '') {
    Write-OpsBar
    $first = $true
    foreach ($line in ($Message -split "`r?`n")) {
        if ($first) { W ($Sym + '  ') $SymColor -NoNewline; $first = $false }
        else { W ($S.Bar + '  ') DarkGray -NoNewline }
        W $line $TextColor
    }
}

function Write-OpsInfo([string]$m)    { Write-OpsBlock $S.Info Blue $m }
function Write-OpsSuccess([string]$m) { Write-OpsBlock $S.Ok Green $m }
function Write-OpsWarn([string]$m)    { Write-OpsBlock $S.Warn Yellow $m }
function Write-OpsError([string]$m)   { Write-OpsBlock $S.Err Red $m }
function Write-OpsStep([string]$m)    { Write-OpsBlock $S.Submit Green $m }
function Write-OpsLine([string]$m, [string]$Color = 'DarkGray') { W ($S.Bar + '  ') DarkGray -NoNewline; W $m $Color }

function Write-OpsNote([string]$Title, [string[]]$Lines) {
    $w = $Title.Length
    foreach ($l in $Lines) { if ($l.Length -gt $w) { $w = $l.Length } }
    $w += 2
    Write-OpsBar
    W ($S.Submit + '  ') Green -NoNewline
    W ($Title + ' ') -NoNewline
    W (($S.H * ($w - $Title.Length - 1)) + $S.TR) DarkGray
    W ($S.Bar + (' ' * ($w + 2)) + $S.Bar) DarkGray
    foreach ($l in $Lines) {
        W ($S.Bar + '  ') DarkGray -NoNewline
        W ($l + (' ' * ($w - $l.Length))) DarkGray -NoNewline
        W $S.Bar DarkGray
    }
    W ($S.Bar + (' ' * ($w + 2)) + $S.Bar) DarkGray
    W ($S.Connect + ($S.H * ($w + 2)) + $S.BR) DarkGray
}

# ----------------------------------------------------------- Pembantu layar
function Get-OpsWidth { try { return [Math]::Max(20, [Console]::WindowWidth - 1) } catch { return 79 } }

# Kosongkan N baris mulai baris $Top lalu kembalikan kursor ke $Top.
function Clear-OpsLines([int]$Top, [int]$Count) {
    $blank = ' ' * (Get-OpsWidth)
    for ($i = 0; $i -lt $Count; $i++) {
        [Console]::SetCursorPosition(0, $Top + $i)
        [Console]::Write($blank)
    }
    [Console]::SetCursorPosition(0, $Top)
}

function Write-OpsSubmitted([string]$Message, [string]$Value) {
    Write-OpsBar
    W ($S.Submit + '  ') Green -NoNewline; W $Message
    W ($S.Bar + '  ') DarkGray -NoNewline; W $Value DarkGray
}

function Stop-OpsCancel {
    try { [Console]::CursorVisible = $true; [Console]::TreatControlCAsInput = $false } catch { }
    W ''
    W ($S.End + '  ') DarkGray -NoNewline
    W 'Dibatalkan.' Red
    W ''
    exit 130
}

function Read-OpsKey {
    $k = [Console]::ReadKey($true)
    if (($k.Modifiers -band [ConsoleModifiers]::Control) -and $k.Key -eq 'C') { Stop-OpsCancel }
    return $k
}

# Baca satu baris lewat ReadKey (bukan ReadLine): Backspace, Esc (hapus
# semua), dan Ctrl+C bekerja walau TreatControlCAsInput aktif.
# -Mask: tampilkan karakter ini sebagai ganti input. -Initial: isi awal.
function Read-OpsLine {
    param([string]$Mask = '', [string]$Initial = '')
    $sb = New-Object System.Text.StringBuilder
    if ($Initial) {
        [void]$sb.Append($Initial)
        if ($Mask) { [Console]::Write($Mask * $Initial.Length) } else { [Console]::Write($Initial) }
    }
    while ($true) {
        $k = Read-OpsKey
        if ($k.Key -eq 'Enter') { break }
        if ($k.Key -eq 'Backspace') {
            if ($sb.Length -gt 0) { [void]$sb.Remove($sb.Length - 1, 1); [Console]::Write("`b `b") }
            continue
        }
        if ($k.Key -eq 'Escape') {
            [Console]::Write(("`b" * $sb.Length) + (' ' * $sb.Length) + ("`b" * $sb.Length))
            [void]$sb.Clear()
            continue
        }
        if ([int]$k.KeyChar -ge 32) {
            [void]$sb.Append($k.KeyChar)
            if ($Mask) { [Console]::Write($Mask) } else { [Console]::Write($k.KeyChar) }
        }
    }
    [Console]::WriteLine()
    return $sb.ToString()
}

# ------------------------------------------------------------------ Prompt
# Validator: scriptblock yang menerima nilai sebagai $args[0] dan mengembalikan
# pesan error (string) bila tidak valid, atau $null bila valid.
function Read-OpsText {
    param([string]$Message, [string]$Default = '', [string]$Hint = '', [scriptblock]$Validate = $null)
    $err = $null
    $retry = ''
    while ($true) {
        $top = [Console]::CursorTop
        $color = 'Cyan'; $sym = $S.Active
        if ($err) { $color = 'Yellow'; $sym = $S.Warn }
        Write-OpsBar
        W ($sym + '  ') $color -NoNewline; W $Message
        W ''
        W $S.End $color -NoNewline
        if ($err) { W ('  ' + $err) Yellow -NoNewline }
        elseif ($Hint -and $Default) { W ('  ' + $Hint + '  (Enter = ' + $Default + ')') DarkGray -NoNewline }
        elseif ($Default) { W ('  Enter = ' + $Default) DarkGray -NoNewline }
        elseif ($Hint) { W ('  ' + $Hint) DarkGray -NoNewline }
        $top = [Console]::CursorTop - 3
        [Console]::SetCursorPosition(0, $top + 2)
        W ($S.Bar + '  ') $color -NoNewline
        $val = (Read-OpsLine -Initial $retry).Trim()
        $retry = $val
        if (-not $val) { $val = $Default }
        $err = $null
        if ($Validate) { $err = & $Validate $val }
        Clear-OpsLines $top 4
        if (-not $err) {
            $show = $val; if (-not $show) { $show = '(kosong)' }
            Write-OpsSubmitted $Message $show
            return $val
        }
    }
}

function Read-OpsPassword {
    param([string]$Message, [scriptblock]$Validate = $null)
    $err = $null
    while ($true) {
        $color = 'Cyan'; $sym = $S.Active
        if ($err) { $color = 'Yellow'; $sym = $S.Warn }
        Write-OpsBar
        W ($sym + '  ') $color -NoNewline; W $Message
        W ''
        W $S.End $color -NoNewline
        if ($err) { W ('  ' + $err) Yellow -NoNewline }
        $top = [Console]::CursorTop - 3
        [Console]::SetCursorPosition(0, $top + 2)
        W ($S.Bar + '  ') $color -NoNewline
        $val = Read-OpsLine -Mask $S.Mask
        $err = $null
        if ($Validate) { $err = & $Validate $val }
        Clear-OpsLines $top 4
        if (-not $err) {
            Write-OpsSubmitted $Message ($S.Mask * 8)
            return $val
        }
    }
}

# Pilihan: array hashtable @{ Value='..'; Label='..'; Hint='..' }
function Read-OpsSelect {
    param([string]$Message, [object[]]$Options, [string]$Default = '')
    $n = $Options.Count
    $cur = 0
    for ($i = 0; $i -lt $n; $i++) { if ($Options[$i].Value -eq $Default) { $cur = $i } }
    $lines = $n + 3
    try { [Console]::CursorVisible = $false } catch { }
    $top = -1
    while ($true) {
        if ($top -ge 0) { Clear-OpsLines $top $lines }
        Write-OpsBar
        W ($S.Active + '  ') Cyan -NoNewline; W $Message
        for ($i = 0; $i -lt $n; $i++) {
            W ($S.Bar + '  ') Cyan -NoNewline
            if ($i -eq $cur) {
                W ($S.On + ' ') Green -NoNewline
                if ($Options[$i].Hint) { W $Options[$i].Label -NoNewline; W (' (' + $Options[$i].Hint + ')') DarkGray }
                else { W $Options[$i].Label }
            } else {
                W ($S.Off + ' ' + $Options[$i].Label) DarkGray
            }
        }
        W $S.End Cyan -NoNewline
        $top = [Console]::CursorTop - ($lines - 1)
        $k = Read-OpsKey
        $ch = [string]$k.KeyChar
        if ($k.Key -eq 'UpArrow' -or $k.Key -eq 'LeftArrow' -or $ch -eq 'k') { $cur = ($cur - 1 + $n) % $n }
        elseif ($k.Key -eq 'DownArrow' -or $k.Key -eq 'RightArrow' -or $k.Key -eq 'Tab' -or $ch -eq 'j') { $cur = ($cur + 1) % $n }
        elseif ($ch -match '^[1-9]$' -and [int]$ch -le $n) { $cur = [int]$ch - 1 }
        elseif ($k.Key -eq 'Enter' -or $k.Key -eq 'Spacebar') { break }
    }
    Clear-OpsLines $top $lines
    try { [Console]::CursorVisible = $true } catch { }
    Write-OpsSubmitted $Message $Options[$cur].Label
    return $Options[$cur].Value
}

function Opt([string]$Value, [string]$Label, [string]$Hint = '') { return @{ Value = $Value; Label = $Label; Hint = $Hint } }

function Read-OpsConfirm {
    param([string]$Message, [bool]$Default = $true)
    $yes = $Default
    try { [Console]::CursorVisible = $false } catch { }
    $top = -1
    while ($true) {
        if ($top -ge 0) { Clear-OpsLines $top 4 }
        Write-OpsBar
        W ($S.Active + '  ') Cyan -NoNewline; W $Message
        W ($S.Bar + '  ') Cyan -NoNewline
        if ($yes) { W ($S.On + ' Ya') Green -NoNewline; W (' / ' + $S.Off + ' Tidak') DarkGray }
        else { W ($S.Off + ' Ya / ') DarkGray -NoNewline; W ($S.On + ' Tidak') Green }
        W $S.End Cyan -NoNewline
        $top = [Console]::CursorTop - 3
        $k = Read-OpsKey
        $ch = ([string]$k.KeyChar).ToLower()
        if ($ch -eq 'y') { $yes = $true; break }
        if ($ch -eq 'n') { $yes = $false; break }
        if ($k.Key -eq 'Enter' -or $k.Key -eq 'Spacebar') { break }
        if ('LeftArrow', 'RightArrow', 'UpArrow', 'DownArrow', 'Tab' -contains [string]$k.Key) { $yes = -not $yes }
    }
    Clear-OpsLines $top 4
    try { [Console]::CursorVisible = $true } catch { }
    if ($yes) { Write-OpsSubmitted $Message 'Ya' } else { Write-OpsSubmitted $Message 'Tidak' }
    return $yes
}

# --------------------------------------------------------------- Progress
# Baris "sedang berjalan" untuk operasi singkat yang berjalan sinkron.
function Start-OpsRunning([string]$Message) {
    Write-OpsBar
    W ($S.Frames[0] + '  ') Magenta -NoNewline
    W ($Message + ' ...') DarkGray -NoNewline
    $script:OpsRunTop = [Console]::CursorTop
    $script:OpsRunStart = Get-Date
}

function Stop-OpsRunning([string]$Message, [bool]$Ok = $true, [string]$Suffix = '') {
    [Console]::SetCursorPosition(0, $script:OpsRunTop)
    [Console]::Write(' ' * (Get-OpsWidth))
    [Console]::SetCursorPosition(0, $script:OpsRunTop)
    $sec = [int]((Get-Date) - $script:OpsRunStart).TotalSeconds
    if ($Ok) { W ($S.Submit + '  ') Green -NoNewline } else { W ($S.Err + '  ') Red -NoNewline }
    W ($Message + ' ') -NoNewline
    if ($Suffix) { W $Suffix DarkGray } else { W ([string]$sec + 's') DarkGray }
}

# Tunggu proses dengan spinner. $Status: scriptblock opsional yang mengembalikan teks status.
function Wait-OpsProcess {
    param([string]$Message, [System.Diagnostics.Process]$Process, [scriptblock]$Status = $null, [scriptblock]$Until = $null)
    Write-OpsBar
    $top = [Console]::CursorTop
    $t0 = Get-Date
    $i = 0
    try { [Console]::CursorVisible = $false } catch { }
    while ($true) {
        if ($Process -and $Process.HasExited) { break }
        if ($Until -and (& $Until)) { break }
        $el = [int]((Get-Date) - $t0).TotalSeconds
        $extra = [string]$el + 's'
        if ($Status) { $extra = (& $Status) + ' | ' + $extra }
        $line = $S.Frames[$i % $S.Frames.Count] + '  ' + $Message + ' ' + $extra
        $w = Get-OpsWidth
        if ($line.Length -gt $w) { $line = $line.Substring(0, $w) }
        [Console]::SetCursorPosition(0, $top)
        [Console]::Write($line + (' ' * ($w - $line.Length)))
        $i++
        Start-Sleep -Milliseconds 150
    }
    [Console]::SetCursorPosition(0, $top)
    [Console]::Write(' ' * (Get-OpsWidth))
    [Console]::SetCursorPosition(0, $top)
    try { [Console]::CursorVisible = $true } catch { }
    return [int]((Get-Date) - $t0).TotalSeconds
}
