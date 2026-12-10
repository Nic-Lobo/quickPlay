# QuickPlay tool: searches a game on Google.
# Usage: websearch.ps1 "<game name>" "<QuickPlay system>"
# The QuickPlay system name is added to the search as it is. Systems that should
# be searched under another name are listed in websearch_change_systems.csv
# (QP_System;WebSearch); an empty WebSearch column searches without a system.
# An empty game name searches for the system only.
# -Extra: words added at the end of the search (eg moby).
param([string]$Name = '', [string]$System = '', [string]$Extra = '')

# remove tags like (USA), (Rev 1), [!]
$Search = $Name -replace '\s*[\(\[][^\)\]]*[\)\]]', ''
$Search = $Search.Trim()

# "Legend of Zelda, The" -> "The Legend of Zelda"
if ($Search -match '^(.*),\s*(The|A|An|Der|Die|Das|Le|La|Les)$') {
    $Search = $Matches[2] + ' ' + $Matches[1]
}

# system: QuickPlay name, unless the change table says otherwise
$Platform = $System.Trim()
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
$Table = Join-Path $ScriptDir 'websearch_change_systems.csv'
if ($Platform -and (Test-Path -LiteralPath $Table)) {
    foreach ($row in (Import-Csv -LiteralPath $Table -Delimiter ';' -Encoding UTF8)) {
        if (("" + $row.QP_System).Trim() -ieq $Platform) {
            $Platform = ("" + $row.WebSearch).Trim()
            break
        }
    }
}

$Text = ((@($Search, $Platform, $Extra.Trim()) | Where-Object { $_ }) -join ' ')
if ($Text -eq '') { exit 1 }

$Url = 'https://www.google.com/search?q=' + [uri]::EscapeDataString($Text)
Start-Process $Url
