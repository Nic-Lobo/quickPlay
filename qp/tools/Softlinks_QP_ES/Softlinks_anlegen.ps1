<#
  Softlinks_anlegen.ps1
  Verbindet QuickPlay-ROM- und Medienordner mit EmulationStation (ES-DE) ueber Verzeichnis-Links.

  Eingabe: Systeme_fuer_Softlinks.txt (im Skriptordner), eine Zeile pro QP-Ordner unter <QP>\data,
           z.B.  Console\1979 - Mattel Intellivision\No-Intro   (oder nur der Ordnername, wenn eindeutig).
           Leere Zeilen und Zeilen mit # werden ignoriert.

  Pro Eintrag:
    1. ROMData.dat NUR in diesem Ordner lesen, erste Spielzeile -> Emulator -> emulators.ini system=
       -> Systemnamen_Zuordnung.csv -> ES-Kurzname
    2. ROM-Ordner = Ordner der ROM aus der ersten Spielzeile; Set (No-Intro / TOSEC) am Pfad erkennen
       (Good-/Merged-Sets werden uebersprungen)
    3. ES\ROMs\<kurz> -> ROM-Ordner verlinken (systeminfo.txt vorher in den ROM-Ordner kopieren)
    4. ES\downloaded_media\<kurz>\<typ> -> <MediaDir>\<System>\<Set>\<qp-typ> verlinken
       (fehlende QP-Ordner werden angelegt, miximages wird nicht verlinkt)

  Bestehende Links (Junction oder /D-Symlink) werden entfernt und neu angelegt (nur der Link, nie das Ziel).
  Leere ES-Ordner werden geloescht, nicht leere in <name>_alt umbenannt und gemeldet.

  Pfade: ESDir, MediaDir (und optional QPDir) stehen in paths.ini im Tools-Hauptordner
         (Ordner ueber diesem Skript); die Parameter -ESDir/-MedienBasis/-QPDir haben Vorrang.

  Standard ist ein TESTLAUF. Mit -Ausfuehren werden die Aenderungen gemacht.
  -AlleAnalysieren: schreibt Softlinks_Analyse.csv fuer ALLE ROMData.dat unter <QP>\data (Hilfe zum Fuellen der Liste).
  -Symlink: echte Symlinks (/D) statt Junctions (/J) - braucht Administratorrechte.
  -Ordner "<Eintrag>": nur diesen einen QP-Ordner bearbeiten statt der Liste (z. B. aus QuickPlay mit %ROMDATA%).
  -Fragen: nach dem Testlauf fragen, ob ausgefuehrt werden soll (fuer den Start aus QuickPlay;
           QuickPlay darf dabei laufen, ES-DE nicht).
#>
[CmdletBinding()]
param(
    [string]$QPDir = '',
    [string]$ESDir = '',
    [string]$MedienBasis = '',
    [string]$Liste = '',
    [string]$Zuordnung = '',
    [switch]$Ausfuehren,
    [switch]$AlleAnalysieren,
    [switch]$Symlink,
    [string]$Ordner = '',
    [switch]$Fragen
)

$ErrorActionPreference = 'Stop'
$SkriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
if (-not $Liste)     { $Liste     = Join-Path $SkriptDir 'Systeme_fuer_Softlinks.txt' }
if (-not $Zuordnung) { $Zuordnung = Join-Path $SkriptDir 'Systemnamen_Zuordnung.csv' }
function Read-ToolPaths([string]$Dir) {
    # [Paths] from paths.ini in the tools root folder (parent of this script's folder), else next to the script
    $r = @{}
    foreach ($d in @((Split-Path $Dir -Parent), $Dir)) {
        if (-not $d) { continue }
        $f = Join-Path $d 'paths.ini'
        if (Test-Path -LiteralPath $f) {
            foreach ($line in [System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::Default)) {
                if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*?)\s*$') { $r[$Matches[1].ToLower()] = $Matches[2].TrimEnd('\') }
            }
            $r['_file'] = $f
            break
        }
    }
    return $r
}
$ToolPaths = Read-ToolPaths $SkriptDir
if (-not $ESDir)       { $ESDir       = $ToolPaths['esdir'] }
if (-not $MedienBasis) { $MedienBasis = $ToolPaths['mediadir'] }
# QP-Ordner: liegt der Skriptordner im QuickPlay-Ordner (direkt oder unter tools\), wird dieser genommen
if (-not $QPDir) {
    $eltern = Split-Path $SkriptDir -Parent
    $grosseltern = Split-Path $eltern -Parent
    if     (Test-Path -LiteralPath (Join-Path $eltern 'dats\emulators.ini'))      { $QPDir = $eltern }
    elseif ($grosseltern -and (Test-Path -LiteralPath (Join-Path $grosseltern 'dats\emulators.ini'))) { $QPDir = $grosseltern }
    else   { $QPDir = $ToolPaths['qpdir'] }
}

$Stamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
$Modus   = if ($Ausfuehren) { 'AUSFUEHREN' } else { 'TESTLAUF' }
$LogFile = Join-Path $SkriptDir ("Softlinks_{0}_{1}.log" -f $Stamp, $Modus)
$Log     = New-Object System.Collections.Generic.List[string]

function Log([string]$Text, [string]$Farbe = 'Gray') { Write-Host $Text -ForegroundColor $Farbe; $Log.Add($Text) }
function Log-Speichern { [System.IO.File]::WriteAllLines($LogFile, $Log, [System.Text.Encoding]::UTF8) }
function Abbruch([string]$t) { Log "`nABBRUCH: $t" 'Red'; Log-Speichern; Write-Host "Log: $LogFile" -ForegroundColor Cyan; exit 1 }

# ES-Medien: ES-DE -> Medientyp QP  (miximages bewusst nicht)
$MedienTypen = [ordered]@{
    '3dboxes'       = '3dboxes'
    'backcovers'    = 'backs'
    'covers'        = 'boxes'
    'fanart'        = 'fanart'
    'manuals'       = 'manuals'
    'marquees'      = 'marquees'
    'physicalmedia' = 'carts'
    'screenshots'   = 'snaps'
    'titlescreens'  = 'titles'
    'videos'        = 'videos'
}

$Latin1 = [System.Text.Encoding]::GetEncoding(28591)
$Trenner = [char]0xAC   # QP-Feldtrenner

Log "=== Softlinks QP <-> ES - $Modus - $(Get-Date) ===" 'Cyan'

# ---------- Grundlagen laden ----------
if (-not $QPDir)       { Abbruch "QuickPlay-Ordner nicht gefunden - in tools\paths.ini QPDir= eintragen" }
if (-not $ESDir)       { Abbruch "ES-DE-Ordner fehlt - in tools\paths.ini ESDir= eintragen" }
if (-not $MedienBasis) { Abbruch "Medienordner fehlt - in tools\paths.ini MediaDir= eintragen" }
$DataDir = Join-Path $QPDir 'data'
$EmuIni  = Join-Path $QPDir 'dats\emulators.ini'
foreach ($p in $DataDir, $EmuIni, $Zuordnung) { if (-not (Test-Path -LiteralPath $p)) { Abbruch "fehlt: $p" } }

$ESRoms = Join-Path $ESDir 'ROMs'
$ESMedia = Join-Path $ESDir 'ES-DE\downloaded_media'
$ESSettings = Join-Path $ESDir 'ES-DE\settings\es_settings.xml'
if (Test-Path -LiteralPath $ESSettings) {
    $x = [System.IO.File]::ReadAllText($ESSettings)
    if ($x -match 'name="ROMDirectory"\s+value="([^"]+)"')   { $ESRoms  = $matches[1] -replace '/', '\' }
    if ($x -match 'name="MediaDirectory"\s+value="([^"]+)"') { $ESMedia = $matches[1] -replace '/', '\' }
}
Log "QP data     : $DataDir"
Log "ES ROMs     : $ESRoms"
Log "ES Medien   : $ESMedia"
Log "QP Medien   : $MedienBasis"
Log ("Link-Art    : {0}" -f $(if ($Symlink) { 'Symlink (/D)' } else { 'Junction (/J)' }))
if (-not (Test-Path -LiteralPath $ESRoms)) { Abbruch "ES-ROM-Ordner fehlt: $ESRoms" }

# Emulator -> System
$EmuSys = @{}
$sek = $null
foreach ($z in [System.IO.File]::ReadAllLines($EmuIni, $Latin1)) {
    if ($z -match '^\s*\[(.+)\]\s*$') { $sek = $matches[1]; continue }
    if ($sek -and $z -match '^\s*system\s*=\s*(.*?)\s*$') { $EmuSys[$sek] = $matches[1] }
}
# QP-System -> ES-Kurzname
$SysES = @{}
foreach ($z in (Import-Csv -LiteralPath $Zuordnung -Delimiter ';' -Encoding UTF8)) {
    $n = ("" + $z.QP_name).Trim(); $e = ("" + $z.ES_name).Trim()
    if (-not $n) { $n = ("" + $z.QP_neu).Trim() }   # older column name
    if ($n -and $e) { $SysES[$n] = $e }
}

# ---------- Hilfsfunktionen ----------
function Lies-Eintrag([string]$ordner) {
    $r = [ordered]@{ Ordner = $ordner; Spiel = ''; Emulator = ''; System = ''; ES = ''; RomDir = ''; Set = ''; Fehler = ''; Roms = @() }
    $dat = Get-ChildItem -LiteralPath $ordner -Filter 'ROMData.dat' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $dat) { $r.Fehler = 'keine ROMData.dat'; return [pscustomobject]$r }
    $zeilen = [System.IO.File]::ReadAllLines($dat.FullName, $Latin1)
    $erste = $null
    foreach ($z in $zeilen) {
        $f = $z.Split($Trenner)
        if ($f.Count -ge 6 -and $f[4].Trim()) {
            if (-not $erste) { $erste = $f }
            try { $r.Roms += [System.IO.Path]::GetFileNameWithoutExtension($f[4].Trim()) } catch { }
        }
    }
    if (-not $erste) { $r.Fehler = 'keine Spielzeile'; return [pscustomobject]$r }
    $r.Spiel = $erste[0]; $r.Emulator = $erste[5]
    $rom = $erste[4].Trim()
    try { $r.RomDir = [System.IO.Path]::GetDirectoryName($rom) } catch { $r.Fehler = "ROM-Pfad ungueltig: $rom"; return [pscustomobject]$r }
    if (-not $r.RomDir) { $r.RomDir = '' }
    if (-not $EmuSys.ContainsKey($r.Emulator)) { $r.Fehler = "Emulator '$($r.Emulator)' nicht in emulators.ini"; return [pscustomobject]$r }
    $r.System = $EmuSys[$r.Emulator]
    if ($SysES.ContainsKey($r.System)) { $r.ES = $SysES[$r.System] } else { $r.Fehler = "System '$($r.System)' hat keinen ES-Namen" }
    if     ($r.RomDir -match '(?i)good|(?<!non[-_ ]?)merged') { $r.Set = 'Good'; if (-not $r.Fehler) { $r.Fehler = 'Good-/Merged-Set - wird nicht verlinkt' } }
    elseif ($r.RomDir -match '(?i)no[- ]?intro') { $r.Set = 'No-Intro' }
    elseif ($r.RomDir -match '(?i)tosec')        { $r.Set = 'TOSEC' }
    return [pscustomobject]$r
}

function Ist-Link([string]$p) {
    $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    return ($i -and ($i.Attributes -band [IO.FileAttributes]::ReparsePoint))
}
function Link-Ziel([string]$p) {
    $i = Get-Item -LiteralPath $p -Force
    $t = @($i.Target)[0]
    if ($t) { $t -replace '^\\\\\?\\', '' } else { '' }
}

# Plant, was an einer Link-Stelle passieren muss. Ergebnis: Aktion + Text
function Plane-Link([string]$link, [string]$ziel) {
    if (-not (Test-Path -LiteralPath $link)) { return @{ A = 'neu'; T = "neu" } }
    if (Ist-Link $link) {
        $alt = Link-Ziel $link
        if ($alt.TrimEnd('\') -ieq $ziel.TrimEnd('\')) { return @{ A = 'ok'; T = 'Link stimmt schon' } }
        return @{ A = 'ersetzen'; T = "alter Link -> $alt wird ersetzt" }
    }
    $inhalt = @(Get-ChildItem -LiteralPath $link -Force)
    $rest = @($inhalt | Where-Object { $_.Name -ine 'systeminfo.txt' })
    if ($rest.Count -eq 0) { return @{ A = 'loeschen'; T = 'leerer Ordner wird geloescht' } }
    return @{ A = 'umbenennen'; T = ("Ordner NICHT leer ({0} Eintraege) -> wird zu {1}_alt" -f $rest.Count, (Split-Path $link -Leaf)) }
}

function Setze-Link([string]$link, [string]$ziel, $plan) {
    switch ($plan.A) {
        'ok'        { return }
        'ersetzen'  { [System.IO.Directory]::Delete($link) }          # entfernt nur den Link
        'loeschen'  {
            $si = Join-Path $link 'systeminfo.txt'
            if (Test-Path -LiteralPath $si) { Remove-Item -LiteralPath $si -Force }
            [System.IO.Directory]::Delete($link)                        # nicht rekursiv
        }
        'umbenennen' {
            $neu = $link + '_alt'; $n = 1
            while (Test-Path -LiteralPath $neu) { $n++; $neu = "{0}_alt{1}" -f $link, $n }
            Rename-Item -LiteralPath $link -NewName (Split-Path $neu -Leaf)
            Log "    umbenannt: $link -> $neu" 'Yellow'
        }
    }
    $eltern = Split-Path $link -Parent
    if (-not (Test-Path -LiteralPath $eltern)) { New-Item -ItemType Directory -Path $eltern -Force | Out-Null }
    $typ = if ($Symlink) { 'SymbolicLink' } else { 'Junction' }
    New-Item -ItemType $typ -Path $link -Value $ziel | Out-Null
}

# Medienordner bestimmen: Set-Unterordner nur waehlen, wenn es mehrere Moeglichkeiten gibt
$MedienNamen = @('snaps','titles','boxes','carts','backs','manuals','3dboxes','fanart','marquees','videos','overlays',
                 'maps','miximages','miximages3d','labels','system','cabinets','flyers','cpanel','cpanels','pcbs','adverts',
                 'extras','icons','controls','photos','playing','snaps2','titles1','more','spines')
function Normal([string]$t) { ($t -replace '[^A-Za-z0-9]', '').ToLower() }
function Finde-Medien([string]$system, [string]$romDir) {
    $sysDir = Join-Path $MedienBasis $system
    if (-not (Test-Path -LiteralPath $sysDir)) { return @{ Pfad = ''; Info = "Ordner fehlt: $sysDir" } }
    $unter = @(Get-ChildItem -LiteralPath $sysDir -Directory -Force -ErrorAction SilentlyContinue)
    $direkt = @($unter | Where-Object { $MedienNamen -contains $_.Name.ToLower() -and $_.Name -ine 'system' -and $_.Name -ine 'more' })
    $sets = @($unter | Where-Object { $MedienNamen -notcontains $_.Name.ToLower() })
    # Set-Ordner, dessen Name im ROM-Pfad vorkommt (z.B. No-Intro, TOSEC, Gamebase)
    $rp = Normal $romDir
    $ns = Normal $system
    if ($ns) { $rp = $rp.Replace($ns, '') }    # Systemname selbst zaehlt nicht als Treffer
    $passend = @($sets | Where-Object { (Normal $_.Name).Length -ge 3 -and $rp.Contains((Normal $_.Name)) } | Sort-Object { $_.Name.Length } -Descending)
    if ($passend.Count -ge 1) { return @{ Pfad = $passend[0].FullName; Info = "Set '$($passend[0].Name)' (passt zum ROM-Pfad)" } }
    if ($direkt.Count -gt 0)  { return @{ Pfad = $sysDir; Info = 'Medien direkt im Systemordner' } }
    if ($sets.Count -eq 1)    { return @{ Pfad = $sets[0].FullName; Info = "einziges Set '$($sets[0].Name)'" } }
    if ($sets.Count -eq 0)    { return @{ Pfad = $sysDir; Info = 'Systemordner (Medienordner werden angelegt)' } }
    return @{ Pfad = ''; Info = ("mehrere Sets, keins passt zum ROM-Pfad: {0}" -f (($sets | ForEach-Object { $_.Name }) -join ', ')) }
}

# ---------- Analyse aller ROMData.dat (Hilfe) ----------
if ($AlleAnalysieren) {
    Log "`nAnalysiere alle ROMData.dat unter $DataDir ..." 'Cyan'
    $alle = Get-ChildItem -LiteralPath $DataDir -Recurse -Filter 'ROMData.dat' -File | ForEach-Object {
        $e = Lies-Eintrag $_.DirectoryName
        $m = if ($e.System) { Finde-Medien $e.System $e.RomDir } else { @{ Pfad = ''; Info = '' } }
        [pscustomobject]@{
            Eintrag = $(if ($_.DirectoryName.Length -gt $DataDir.TrimEnd('\').Length) { $_.DirectoryName.Substring($DataDir.TrimEnd('\').Length + 1) } else { '(data)' }); System = $e.System; ES = $e.ES; Set = $e.Set
            Spiele = $e.Roms.Count; RomOrdner = $e.RomDir; Medienordner = $m.Pfad; Medien_Info = $m.Info; Hinweis = $e.Fehler
        }
    }
    $ziel = Join-Path $SkriptDir 'Softlinks_Analyse.csv'
    $alle | Export-Csv -LiteralPath $ziel -Delimiter ';' -NoTypeInformation -Encoding UTF8
    Log ("{0} Ordner analysiert, davon verlinkbar: {1}" -f @($alle).Count, @($alle | Where-Object { -not $_.Hinweis }).Count) 'Green'
    Log "Ergebnis: $ziel"
    Log-Speichern; exit 0
}

# ---------- Liste lesen (oder nur der eine Ordner aus -Ordner) ----------
if ($Ordner) {
    $Eintraege = @($Ordner.Trim().Trim('\'))
    Log "`nNur dieser Ordner (Parameter -Ordner): $($Eintraege[0])"
} else {
    if (-not (Test-Path -LiteralPath $Liste)) { Abbruch "Liste fehlt: $Liste  (Tipp: mit -AlleAnalysieren eine Uebersicht erzeugen)" }
    $Eintraege = @([System.IO.File]::ReadAllLines($Liste) | ForEach-Object { $_.Trim().Trim('\') } | Where-Object { $_ -and -not $_.StartsWith('#') })
    Log ("`nEintraege in der Liste: {0}" -f $Eintraege.Count)
}

$AlleOrdner = $null
$Plan = New-Object System.Collections.Generic.List[object]
$ESbelegt = @{}

foreach ($zeile in $Eintraege) {
    Log "`n### $zeile" 'Cyan'
    $ordner = Join-Path $DataDir $zeile
    if (-not (Test-Path -LiteralPath $ordner -PathType Container)) {
        if (-not $AlleOrdner) { $AlleOrdner = @(Get-ChildItem -LiteralPath $DataDir -Recurse -Directory) }
        $treffer = @($AlleOrdner | Where-Object { $_.Name -ieq $zeile })
        if ($treffer.Count -ne 1) { Log ("  FEHLER: Ordner nicht gefunden oder nicht eindeutig ({0} Treffer)" -f $treffer.Count) 'Red'; continue }
        $ordner = $treffer[0].FullName
    }
    $e = Lies-Eintrag $ordner
    Log "  Spiel/Emulator : $($e.Spiel) / $($e.Emulator)"
    Log "  System         : $($e.System)  ->  ES: $($e.ES)"
    Log "  ROM-Ordner     : $($e.RomDir)"
    if ($e.Fehler) { Log "  UEBERSPRUNGEN: $($e.Fehler)" 'Yellow'; continue }
    if (-not (Test-Path -LiteralPath $e.RomDir -PathType Container)) { Log "  UEBERSPRUNGEN: ROM-Ordner existiert nicht" 'Yellow'; continue }
    if ($ESbelegt.ContainsKey($e.ES)) { Log "  UEBERSPRUNGEN: ES-System '$($e.ES)' ist schon durch '$($ESbelegt[$e.ES])' belegt" 'Yellow'; continue }
    $ESbelegt[$e.ES] = $zeile

    # ROM-Link
    $romLink = Join-Path $ESRoms $e.ES
    $rp = Plane-Link $romLink $e.RomDir
    Log "  ROMs   : $romLink  ->  $($e.RomDir)   [$($rp.T)]"
    $siQuelle = $null
    if (Test-Path -LiteralPath (Join-Path $romLink 'systeminfo.txt')) { $siQuelle = Join-Path $romLink 'systeminfo.txt' }
    $siZiel = Join-Path $e.RomDir 'systeminfo.txt'
    if ($siQuelle -and ($rp.A -ne 'ok')) { Log "           systeminfo.txt wird in den ROM-Ordner kopiert" }
    elseif (-not $siQuelle -and -not (Test-Path -LiteralPath $siZiel)) { Log "           Hinweis: keine systeminfo.txt gefunden" 'Yellow' }
    $Plan.Add([pscustomobject]@{ Link = $romLink; Ziel = $e.RomDir; P = $rp; SI = $siQuelle; SIZiel = $siZiel; Anlegen = $false })

    # Medien-Links
    $m = Finde-Medien $e.System $e.RomDir
    if (-not $m.Pfad) { Log "  Medien : UEBERSPRUNGEN - $($m.Info)" 'Yellow'; continue }
    $setMedien = $m.Pfad
    Log "  Medien : $setMedien   [$($m.Info)]"
    $romNamen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $e.Roms | ForEach-Object { [void]$romNamen.Add($_) }
    foreach ($esTyp in $MedienTypen.Keys) {
        $qpOrdner = Join-Path $setMedien $MedienTypen[$esTyp]
        $link = Join-Path (Join-Path $ESMedia $e.ES) $esTyp
        $mp = Plane-Link $link $qpOrdner
        $info = 'Ordner fehlt, wird angelegt'
        if (Test-Path -LiteralPath $qpOrdner) {
            $dateien = @(Get-ChildItem -LiteralPath $qpOrdner -File -ErrorAction SilentlyContinue)
            $passend = @($dateien | Where-Object { $romNamen.Contains($_.BaseName) }).Count
            $info = "{0} Dateien, {1} von {2} Spielen haben ein passendes Medium" -f $dateien.Count, $passend, $romNamen.Count
        }
        Log ("  {0,-13} -> {1,-8} {2}   [{3}]" -f $esTyp, $MedienTypen[$esTyp], $info, $mp.T)
        $Plan.Add([pscustomobject]@{ Link = $link; Ziel = $qpOrdner; P = $mp; SI = $null; SIZiel = $null; Anlegen = -not (Test-Path -LiteralPath $qpOrdner) })
    }
}

$aend = @($Plan | Where-Object { $_.P.A -ne 'ok' })
Log ("`n--- Zusammenfassung: {0} Links, davon {1} zu aendern ---" -f $Plan.Count, $aend.Count) 'Cyan'
$aend | Group-Object { $_.P.A } | ForEach-Object { Log ("  {0}: {1}" -f $_.Name, $_.Count) }
$um = @($aend | Where-Object { $_.P.A -eq 'umbenennen' })
if ($um.Count) { Log "  ACHTUNG: nicht leere ES-Ordner werden in *_alt umbenannt:" 'Yellow'; $um | ForEach-Object { Log "    $($_.Link)" 'Yellow' } }

if (-not $Ausfuehren -and $Fragen) {
    if ($aend.Count -eq 0) {
        Log "`nAlles ist schon verlinkt - nichts zu tun." 'Green'
        Log-Speichern; Write-Host "Log: $LogFile" -ForegroundColor Cyan; exit 0
    }
    $antwort = Read-Host "`nJetzt ausfuehren? ES-DE muss dafuer geschlossen sein. (J/N)"
    if ($antwort -match '^(?i)j') {
        $Ausfuehren = $true
        $LogFile = Join-Path $SkriptDir ("Softlinks_{0}_AUSFUEHREN.log" -f $Stamp)
        Log "`nAusfuehren bestaetigt." 'Cyan'
    } else {
        Log "`nAbgebrochen - nichts geaendert." 'Green'
        Log-Speichern; Write-Host "Log: $LogFile" -ForegroundColor Cyan; exit 0
    }
}

if (-not $Ausfuehren) {
    Log "`nTESTLAUF - nichts geaendert. Zum Ausfuehren: Softlinks_AUSFUEHREN.bat" 'Green'
    Log-Speichern; Write-Host "Log: $LogFile" -ForegroundColor Cyan; exit 0
}

# ---------- Ausfuehren ----------
# Aus QuickPlay gestartet (-Fragen) darf QuickPlay laufen, ES-DE nicht
$laeuft = if ($Fragen) { '^(?i)(ES-DE|EmulationStation)$' } else { '^(?i)(ES-DE|EmulationStation|qp)$' }
if (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match $laeuft }) {
    if ($Fragen) { Abbruch "ES-DE laeuft noch - bitte schliessen." }
    Abbruch "ES-DE oder QuickPlay laeuft noch - bitte schliessen."
}
$ok = 0; $fehl = 0
$Protokoll = New-Object System.Collections.Generic.List[string]
$Protokoll.Add('Link;Ziel;Aktion')
foreach ($p in $aend) {
    try {
        if ($p.SI -and -not (Test-Path -LiteralPath $p.SIZiel)) { Copy-Item -LiteralPath $p.SI -Destination $p.SIZiel }
        elseif ($p.SI -and ((Get-Item -LiteralPath $p.SI).FullName -ine (Get-Item -LiteralPath $p.SIZiel).FullName)) { Copy-Item -LiteralPath $p.SI -Destination $p.SIZiel -Force }
        if ($p.Anlegen -and -not (Test-Path -LiteralPath $p.Ziel)) { New-Item -ItemType Directory -Path $p.Ziel -Force | Out-Null }
        Setze-Link $p.Link $p.Ziel $p.P
        $Protokoll.Add(("{0};{1};{2}" -f $p.Link, $p.Ziel, $p.P.A))
        $ok++
    } catch { $fehl++; Log "  FEHLER: $($p.Link) - $($_.Exception.Message)" 'Red' }
}
[System.IO.File]::WriteAllLines((Join-Path $SkriptDir "Softlinks_angelegt_$Stamp.csv"), $Protokoll, [System.Text.Encoding]::UTF8)
Log ("`n{0} Links angelegt/ersetzt, {1} Fehler" -f $ok, $fehl) $(if ($fehl) { 'Red' } else { 'Green' })
Log "Liste der Links: Softlinks_angelegt_$Stamp.csv"
Log-Speichern
Write-Host "Log: $LogFile" -ForegroundColor Cyan
