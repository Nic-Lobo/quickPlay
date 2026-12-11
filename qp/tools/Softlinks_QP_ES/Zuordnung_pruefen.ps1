<#
  Zuordnung_pruefen.ps1
  Vergleicht Systemnamen_Zuordnung.csv (Spalte QP_name) mit <QP>\dats\systems.dat
  und zeigt, welche Systeme nicht uebereinstimmen (z. B. nach dem Umbenennen eines Systems).
  Es wird nichts geaendert.

  Geprueft wird:
    1. QP_name aus der CSV, der in systems.dat fehlt (umbenannt oder geloescht) -> muss korrigiert werden
       (mit Vorschlag, wenn ein aehnlicher Name in systems.dat steht)
    2. Systeme aus systems.dat, die nicht in der CSV stehen (nur zur Info: meist kein ES-Pendant)
    3. doppelte QP_name und leere ES_name in der CSV
    4. ES_name, die es in ES-DE nicht gibt (nur wenn ESDir in paths.ini steht und es_systems.xml gefunden wird)

  QP-Ordner: wie bei Softlinks_anlegen.ps1 (Skript liegt in <QP>\tools\Softlinks_QP_ES), sonst QPDir aus paths.ini.
  Ergebnis auch in Zuordnung_pruefen.log im Skriptordner.
#>
[CmdletBinding()]
param(
    [string]$QPDir = '',
    [string]$ESDir = '',
    [string]$Zuordnung = ''
)

$ErrorActionPreference = 'Stop'
$SkriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
if (-not $Zuordnung) { $Zuordnung = Join-Path $SkriptDir 'Systemnamen_Zuordnung.csv' }

function Read-ToolPaths([string]$Dir) {
    $r = @{}
    foreach ($d in @((Split-Path $Dir -Parent), $Dir)) {
        if (-not $d) { continue }
        $f = Join-Path $d 'paths.ini'
        if (Test-Path -LiteralPath $f) {
            foreach ($line in [System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::Default)) {
                if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*?)\s*$') { $r[$Matches[1].ToLower()] = $Matches[2].TrimEnd('\') }
            }
            break
        }
    }
    return $r
}
$ToolPaths = Read-ToolPaths $SkriptDir
if (-not $ESDir) { $ESDir = $ToolPaths['esdir'] }
if (-not $QPDir) {
    $eltern = Split-Path $SkriptDir -Parent
    $grosseltern = Split-Path $eltern -Parent
    if     (Test-Path -LiteralPath (Join-Path $eltern 'dats\systems.dat')) { $QPDir = $eltern }
    elseif ($grosseltern -and (Test-Path -LiteralPath (Join-Path $grosseltern 'dats\systems.dat'))) { $QPDir = $grosseltern }
    else   { $QPDir = $ToolPaths['qpdir'] }
}

$Log = New-Object System.Collections.Generic.List[string]
function Out-Zeile([string]$Text = '', [string]$Farbe = '') {
    if ($Farbe) { Write-Host $Text -ForegroundColor $Farbe } else { Write-Host $Text }
    $Log.Add($Text)
}

# ---- Dateien lesen ----
if (-not $QPDir) { throw 'QuickPlay-Ordner nicht gefunden. Skript in <QuickPlay>\tools\Softlinks_QP_ES legen oder QPDir in paths.ini eintragen.' }
$SysDat = Join-Path $QPDir 'dats\systems.dat'
if (-not (Test-Path -LiteralPath $SysDat))    { throw "systems.dat nicht gefunden: $SysDat" }
if (-not (Test-Path -LiteralPath $Zuordnung)) { throw "Zuordnung nicht gefunden: $Zuordnung" }

# systems.dat ist ANSI
$Systeme = New-Object System.Collections.Generic.List[string]
foreach ($l in [System.IO.File]::ReadAllLines($SysDat, [System.Text.Encoding]::Default)) {
    $t = $l.Trim()
    if ($t) { $Systeme.Add($t) }
}
$SysExakt = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
foreach ($s in $Systeme) { [void]$SysExakt.Add($s) }

$Zeilen = @(Import-Csv -LiteralPath $Zuordnung -Delimiter ';' -Encoding UTF8)
$Spalte = 'QP_name'
if ($Zeilen.Count -gt 0 -and -not ($Zeilen[0].PSObject.Properties.Name -contains 'QP_name')) {
    if ($Zeilen[0].PSObject.Properties.Name -contains 'QP_neu') { $Spalte = 'QP_neu' }
    else { throw 'Spalte QP_name fehlt in der Zuordnung.' }
}
$CsvNamen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)

Out-Zeile "Pruefung Systemnamen_Zuordnung.csv <-> systems.dat   $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
Out-Zeile "systems.dat : $SysDat ($($Systeme.Count) Systeme)"
Out-Zeile "Zuordnung   : $Zuordnung ($($Zeilen.Count) Eintraege)"
Out-Zeile ''

# Vorschlag fuer einen fehlenden Namen: gleicher Name in anderer Schreibweise, sonst Namen, die ihn enthalten / in ihm stecken
function Get-Vorschlag([string]$Name) {
    $treffer = @($Systeme | Where-Object { $_ -ieq $Name })
    if ($treffer.Count) { return "nur Gross-/Kleinschreibung anders: '$($treffer[0])'" }
    $kern = ($Name -replace '\(.*?\)', '').Trim()
    $treffer = @($Systeme | Where-Object {
        -not $CsvNamen.Contains($_) -and $kern.Length -ge 4 -and
        ($_.IndexOf($kern, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $kern.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
    if ($treffer.Count) { return 'evtl.: ' + (($treffer | Select-Object -First 3 | ForEach-Object { "'$_'" }) -join ', ') }
    return ''
}

# ---- 1. + 3. CSV pruefen ----
$Fehlend = New-Object System.Collections.Generic.List[object]
$Doppelt = New-Object System.Collections.Generic.List[string]
$OhneES  = New-Object System.Collections.Generic.List[string]
foreach ($z in $Zeilen) {
    $n = ("" + $z.$Spalte).Trim()
    $e = ("" + $z.ES_name).Trim()
    if (-not $n) { continue }
    if (-not $CsvNamen.Add($n)) { $Doppelt.Add($n) }
    if (-not $e) { $OhneES.Add($n) }
    if (-not $SysExakt.Contains($n)) { $Fehlend.Add([pscustomobject]@{ Name = $n; ES = $e }) }
}

$Probleme = 0
if ($Fehlend.Count) {
    Out-Zeile "In der Zuordnung, aber NICHT in systems.dat ($($Fehlend.Count)) - bitte in der CSV korrigieren:" 'Red'
    foreach ($f in $Fehlend) {
        $v = Get-Vorschlag $f.Name
        Out-Zeile ("  {0}  (ES: {1})" -f $f.Name, $f.ES) 'Red'
        if ($v) { Out-Zeile "      -> $v" 'Yellow' }
    }
    Out-Zeile ''
    $Probleme += $Fehlend.Count
} else {
    Out-Zeile 'Alle Systeme der Zuordnung stehen in systems.dat.' 'Green'
    Out-Zeile ''
}
if ($Doppelt.Count) {
    Out-Zeile "Doppelt in der Zuordnung ($($Doppelt.Count)):" 'Red'
    foreach ($d in $Doppelt) { Out-Zeile "  $d" 'Red' }
    Out-Zeile ''
    $Probleme += $Doppelt.Count
}
if ($OhneES.Count) {
    Out-Zeile "Ohne ES_name ($($OhneES.Count)):" 'Red'
    foreach ($o in $OhneES) { Out-Zeile "  $o" 'Red' }
    Out-Zeile ''
    $Probleme += $OhneES.Count
}

# ---- 4. ES-Kurznamen gegen es_systems.xml ----
if ($ESDir) {
    $EsKurz = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $xmlDateien = @(
        (Join-Path $ESDir 'resources\systems\windows\es_systems.xml'),
        (Join-Path $ESDir 'ES-DE\custom_systems\es_systems.xml')
    ) | Where-Object { Test-Path -LiteralPath $_ }
    foreach ($x in $xmlDateien) {
        try {
            [xml]$doc = [System.IO.File]::ReadAllText($x, [System.Text.Encoding]::UTF8)
            foreach ($s in $doc.SelectNodes('//system/name')) { [void]$EsKurz.Add($s.InnerText.Trim()) }
        } catch { Out-Zeile "Konnte $x nicht lesen: $($_.Exception.Message)" 'Yellow' }
    }
    if ($EsKurz.Count) {
        $Unbekannt = @($Zeilen | Where-Object { $e = ("" + $_.ES_name).Trim(); $e -and -not $EsKurz.Contains($e) })
        if ($Unbekannt.Count) {
            Out-Zeile "ES_name, die es in ES-DE nicht gibt ($($Unbekannt.Count)):" 'Red'
            foreach ($u in $Unbekannt) { Out-Zeile ("  {0}  (QP: {1})" -f $u.ES_name, $u.$Spalte) 'Red' }
            Out-Zeile ''
            $Probleme += $Unbekannt.Count
        } else {
            Out-Zeile "Alle ES_name gibt es in ES-DE ($($EsKurz.Count) ES-Systeme gelesen)." 'Green'
            Out-Zeile ''
        }
    } else {
        Out-Zeile "es_systems.xml unter $ESDir nicht gefunden - ES-Kurznamen nicht geprueft." 'Yellow'
        Out-Zeile ''
    }
} else {
    Out-Zeile 'ESDir nicht in paths.ini - ES-Kurznamen nicht geprueft.' 'DarkGray'
    Out-Zeile ''
}

# ---- 2. systems.dat-Systeme ohne Eintrag (Info) ----
$OhneZuordnung = @($Systeme | Where-Object { -not $CsvNamen.Contains($_) })
Out-Zeile "Nur zur Info - in systems.dat, aber nicht in der Zuordnung ($($OhneZuordnung.Count)):" 'Cyan'
Out-Zeile '  (meist Systeme ohne ES-Pendant; fuer Softlinks nur noetig, wenn es eins gibt)' 'DarkGray'
foreach ($o in $OhneZuordnung) { Out-Zeile "  $o" }
Out-Zeile ''

if ($Probleme) { Out-Zeile "Ergebnis: $Probleme Abweichung(en) - siehe rot." 'Red' }
else           { Out-Zeile 'Ergebnis: Zuordnung passt zu systems.dat.' 'Green' }

$LogFile = Join-Path $SkriptDir 'Zuordnung_pruefen.log'
[System.IO.File]::WriteAllLines($LogFile, $Log, (New-Object System.Text.UTF8Encoding($true)))
Write-Host ''
Write-Host "Liste gespeichert: $LogFile" -ForegroundColor DarkGray
