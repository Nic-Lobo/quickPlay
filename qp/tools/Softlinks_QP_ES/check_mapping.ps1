<#
  check_mapping.ps1
  Compares system_name_mapping.csv (column QP_name) with <QP>\dats\systems.dat
  and shows which systems do not match (e.g. after a system was renamed).
  Nothing is changed.

  Checks:
    1. QP_name in the CSV that is missing in systems.dat (renamed or deleted) -> must be corrected
       (with a suggestion if a similar name is in systems.dat)
    2. systems in systems.dat that are not in the CSV (information only: usually no ES counterpart)
    3. duplicate QP_name and empty ES_name in the CSV
    4. ES_name that does not exist in ES-DE (only if ESDir is set in paths.ini and es_systems.xml is found)

  QP folder: as for create_softlinks.ps1 (script in <QP>\tools\Softlinks_QP_ES), else QPDir from paths.ini.
  The result is also written to check_mapping.log in the script folder.
#>
[CmdletBinding()]
param(
    [string]$QPDir = '',
    [string]$ESDir = '',
    [string]$Mapping = ''
)

$ErrorActionPreference = 'Stop'
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
if (-not $Mapping) { $Mapping = Join-Path $ScriptDir 'system_name_mapping.csv' }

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
$ToolPaths = Read-ToolPaths $ScriptDir
if (-not $ESDir) { $ESDir = $ToolPaths['esdir'] }
if (-not $QPDir) {
    $parent = Split-Path $ScriptDir -Parent
    $grandParent = Split-Path $parent -Parent
    if     (Test-Path -LiteralPath (Join-Path $parent 'dats\systems.dat')) { $QPDir = $parent }
    elseif ($grandParent -and (Test-Path -LiteralPath (Join-Path $grandParent 'dats\systems.dat'))) { $QPDir = $grandParent }
    else   { $QPDir = $ToolPaths['qpdir'] }
}

$Log = New-Object System.Collections.Generic.List[string]
function Out-Line([string]$Text = '', [string]$Colour = '') {
    if ($Colour) { Write-Host $Text -ForegroundColor $Colour } else { Write-Host $Text }
    $Log.Add($Text)
}

# ---- read the files ----
if (-not $QPDir) { throw 'QuickPlay folder not found. Put the script into <QuickPlay>\tools\Softlinks_QP_ES or set QPDir in paths.ini.' }
$SysDat = Join-Path $QPDir 'dats\systems.dat'
if (-not (Test-Path -LiteralPath $SysDat))  { throw "systems.dat not found: $SysDat" }
if (-not (Test-Path -LiteralPath $Mapping)) { throw "mapping not found: $Mapping" }

# systems.dat is ANSI
$Systems = New-Object System.Collections.Generic.List[string]
foreach ($l in [System.IO.File]::ReadAllLines($SysDat, [System.Text.Encoding]::Default)) {
    $t = $l.Trim()
    if ($t) { $Systems.Add($t) }
}
$SysExact = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
foreach ($s in $Systems) { [void]$SysExact.Add($s) }

$Rows = @(Import-Csv -LiteralPath $Mapping -Delimiter ';' -Encoding UTF8)
$Column = 'QP_name'
if ($Rows.Count -gt 0 -and -not ($Rows[0].PSObject.Properties.Name -contains 'QP_name')) {
    if ($Rows[0].PSObject.Properties.Name -contains 'QP_neu') { $Column = 'QP_neu' }
    else { throw 'Column QP_name is missing in the mapping.' }
}
$CsvNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)

Out-Line "Check system_name_mapping.csv <-> systems.dat   $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
Out-Line "systems.dat : $SysDat ($($Systems.Count) systems)"
Out-Line "Mapping     : $Mapping ($($Rows.Count) entries)"
Out-Line ''

# suggestion for a missing name: the same name in other letter case, else names that contain it / are part of it
function Get-Suggestion([string]$Name) {
    $hits = @($Systems | Where-Object { $_ -ieq $Name })
    if ($hits.Count) { return "only the letter case differs: '$($hits[0])'" }
    $core = ($Name -replace '\(.*?\)', '').Trim()
    $hits = @($Systems | Where-Object {
        -not $CsvNames.Contains($_) -and $core.Length -ge 4 -and
        ($_.IndexOf($core, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $core.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
    if ($hits.Count) { return 'maybe: ' + (($hits | Select-Object -First 3 | ForEach-Object { "'$_'" }) -join ', ') }
    return ''
}

# ---- 1. + 3. check the CSV ----
$Missing   = New-Object System.Collections.Generic.List[object]
$Duplicate = New-Object System.Collections.Generic.List[string]
$NoES      = New-Object System.Collections.Generic.List[string]
foreach ($z in $Rows) {
    $n = ("" + $z.$Column).Trim()
    $e = ("" + $z.ES_name).Trim()
    if (-not $n) { continue }
    if (-not $CsvNames.Add($n)) { $Duplicate.Add($n) }
    if (-not $e) { $NoES.Add($n) }
    if (-not $SysExact.Contains($n)) { $Missing.Add([pscustomobject]@{ Name = $n; ES = $e }) }
}

$Problems = 0
if ($Missing.Count) {
    Out-Line "In the mapping, but NOT in systems.dat ($($Missing.Count)) - please correct them in the CSV:" 'Red'
    foreach ($f in $Missing) {
        $v = Get-Suggestion $f.Name
        Out-Line ("  {0}  (ES: {1})" -f $f.Name, $f.ES) 'Red'
        if ($v) { Out-Line "      -> $v" 'Yellow' }
    }
    Out-Line ''
    $Problems += $Missing.Count
} else {
    Out-Line 'All systems of the mapping are in systems.dat.' 'Green'
    Out-Line ''
}
if ($Duplicate.Count) {
    Out-Line "Duplicates in the mapping ($($Duplicate.Count)):" 'Red'
    foreach ($d in $Duplicate) { Out-Line "  $d" 'Red' }
    Out-Line ''
    $Problems += $Duplicate.Count
}
if ($NoES.Count) {
    Out-Line "Without ES_name ($($NoES.Count)):" 'Red'
    foreach ($o in $NoES) { Out-Line "  $o" 'Red' }
    Out-Line ''
    $Problems += $NoES.Count
}

# ---- 4. ES short names against es_systems.xml ----
if ($ESDir) {
    $EsShort = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $xmlFiles = @(
        (Join-Path $ESDir 'resources\systems\windows\es_systems.xml'),
        (Join-Path $ESDir 'ES-DE\custom_systems\es_systems.xml')
    ) | Where-Object { Test-Path -LiteralPath $_ }
    foreach ($x in $xmlFiles) {
        try {
            [xml]$doc = [System.IO.File]::ReadAllText($x, [System.Text.Encoding]::UTF8)
            foreach ($s in $doc.SelectNodes('//system/name')) { [void]$EsShort.Add($s.InnerText.Trim()) }
        } catch { Out-Line "Could not read $x : $($_.Exception.Message)" 'Yellow' }
    }
    if ($EsShort.Count) {
        $Unknown = @($Rows | Where-Object { $e = ("" + $_.ES_name).Trim(); $e -and -not $EsShort.Contains($e) })
        if ($Unknown.Count) {
            Out-Line "ES_name that does not exist in ES-DE ($($Unknown.Count)):" 'Red'
            foreach ($u in $Unknown) { Out-Line ("  {0}  (QP: {1})" -f $u.ES_name, $u.$Column) 'Red' }
            Out-Line ''
            $Problems += $Unknown.Count
        } else {
            Out-Line "All ES_name exist in ES-DE ($($EsShort.Count) ES systems read)." 'Green'
            Out-Line ''
        }
    } else {
        Out-Line "es_systems.xml not found below $ESDir - ES short names not checked." 'Yellow'
        Out-Line ''
    }
} else {
    Out-Line 'ESDir not set in paths.ini - ES short names not checked.' 'DarkGray'
    Out-Line ''
}

# ---- 2. systems.dat systems without an entry (information) ----
$NotMapped = @($Systems | Where-Object { -not $CsvNames.Contains($_) })
Out-Line "Information only - in systems.dat, but not in the mapping ($($NotMapped.Count)):" 'Cyan'
Out-Line '  (mostly systems without an ES counterpart; only needed for softlinks if there is one)' 'DarkGray'
foreach ($o in $NotMapped) { Out-Line "  $o" }
Out-Line ''

if ($Problems) { Out-Line "Result: $Problems difference(s) - see red." 'Red' }
else           { Out-Line 'Result: the mapping matches systems.dat.' 'Green' }

$LogFile = Join-Path $ScriptDir 'check_mapping.log'
[System.IO.File]::WriteAllLines($LogFile, $Log, (New-Object System.Text.UTF8Encoding($true)))
Write-Host ''
Write-Host "List saved: $LogFile" -ForegroundColor DarkGray
