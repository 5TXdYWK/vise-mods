param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Patterns)
# Dump matching native evidence lines from VISE disassembly docs.
$docs = @("C:\Vidya\VISE\docs\natives-verified-1.0.2.1.md") + (Get-ChildItem C:\Vidya\VISE\docs\re-shards\*.md | ForEach-Object { $_.FullName })
foreach ($pat in $Patterns) {
    Write-Output "### $pat"
    $hits = Select-String -Path $docs -Pattern $pat -SimpleMatch | Where-Object { $_.Line -match '^\|\s*`' }
    if (-not $hits) { Write-Output "  (no table row)" }
    foreach ($h in $hits) {
        $line = $h.Line
        Write-Output ("  [{0}] {1}" -f $h.Filename, $line)
    }
}
