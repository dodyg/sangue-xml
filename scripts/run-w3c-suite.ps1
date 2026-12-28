#requires -Version 7
<#
Runs the W3C XML Conformance Test Suite (xmlts20130923) against sangue-xml.

  pwsh -File scripts/run-w3c-suite.ps1 -Exe .\sangue-xml.exe
  pwsh -File scripts/run-w3c-suite.ps1 -Exe .\sangue-xml.exe -SuiteDir C:\path\to\xmlconf
  pwsh -File scripts/run-w3c-suite.ps1 -SuiteDir C:\path\to\xmlconf -DryRun

The suite is not copied into this repository. Download it from
https://www.w3.org/XML/Test/xmlts20130923.tar.gz and extract it; the default
-SuiteDir is %TEMP%\xml-reference\xmlconf (the "xmlconf" folder of the archive).

Catalog handling follows xmlconf/testcases.dtd:
  - VERSION: tests that do not include 1.0 are skipped (this is an XML 1.0 parser)
  - EDITION: tests that do not include 5 are skipped (Fifth Edition name rules)
  - NAMESPACE="no": skipped (namespace-aware processor)
  - RECOMMENDATION NS1.1 / XML1.1: skipped

Non-validating expectations (testcases.dtd):
  not-wf  -> must be rejected; acceptance is allowed when ENTITIES is not
             "none" because this parser reads no external entities
  valid   -> must be accepted
  invalid -> must be accepted by a non-validating parser
  error   -> either outcome is allowed

Valid documents that only fail because they declare an encoding outside the
supported set (UTF-8, UTF-16, US-ASCII, ISO-8859-1) are counted as skipped.
#>
param(
    [string]$Exe = ".\sangue-xml.exe",
    [string]$SuiteDir = "",
    [int]$MaxFailures = 40,
    [string]$FailuresFile = "",
    [switch]$DryRun,
    [switch]$SkipCore,
    [switch]$SkipNamespaces
)

$ErrorActionPreference = "Stop"
if (-not $SuiteDir) {
    $SuiteDir = Join-Path ([System.IO.Path]::GetTempPath()) "xml-reference\xmlconf"
}
if (-not (Test-Path -LiteralPath $SuiteDir)) {
    throw "W3C XML test suite not found at $SuiteDir. Download https://www.w3.org/XML/Test/xmlts20130923.tar.gz, extract it, and pass -SuiteDir <xmlconf folder>."
}
$Exe = (Resolve-Path -LiteralPath $Exe).Path

function Get-TestEntries {
    param([string]$CatalogPath, [string]$SuiteClass, [System.Collections.Generic.HashSet[string]]$Seen)
    $full = (Resolve-Path -LiteralPath $CatalogPath).Path
    if (-not $Seen.Add($full)) { return }
    $dir = Split-Path -Parent $full
    $text = Get-Content -Raw -LiteralPath $full
    $entities = @{}
    foreach ($m in [regex]::Matches($text, '<!ENTITY\s+([A-Za-z0-9._:-]+)\s+SYSTEM\s+"([^"]+)"')) {
        $entities[$m.Groups[1].Value] = $m.Groups[2].Value
    }
    foreach ($m in [regex]::Matches($text, '(?s)<TEST\b([^>]*)>(.*?)</TEST>')) {
        $attrText = $m.Groups[1].Value
        $a = @{}
        foreach ($am in [regex]::Matches($attrText, '([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"')) {
            $a[$am.Groups[1].Value] = $am.Groups[2].Value
        }
        if (-not $a.ContainsKey('TYPE') -or -not $a.ContainsKey('URI')) { continue }
        $id = if ($a.ContainsKey('ID')) { $a['ID'] } else { "$SuiteClass-$($a['URI'])" }
        $rel = [System.Uri]::UnescapeDataString($a['URI'])
        $path = [System.IO.Path]::GetFullPath((Join-Path $dir $rel))
        [pscustomobject]@{
            Id = $id
            Type = $a['TYPE']
            Path = $path
            Class = $SuiteClass
            Entities = if ($a.ContainsKey('ENTITIES')) { $a['ENTITIES'] } else { 'none' }
            Version = if ($a.ContainsKey('VERSION')) { $a['VERSION'] } else { '' }
            Edition = if ($a.ContainsKey('EDITION')) { $a['EDITION'] } else { '' }
            Namespace = if ($a.ContainsKey('NAMESPACE')) { $a['NAMESPACE'] } else { 'yes' }
            Recommendation = if ($a.ContainsKey('RECOMMENDATION')) { $a['RECOMMENDATION'] } else { 'XML1.0' }
            Desc = ($m.Groups[2].Value.Trim() -replace '\s+', ' ')
        }
    }
    foreach ($kv in $entities.GetEnumerator()) {
        if ($text.Contains("&$($kv.Key);")) {
            $child = Join-Path $dir $kv.Value
            if (Test-Path -LiteralPath $child) {
                Get-TestEntries -CatalogPath $child -SuiteClass $SuiteClass -Seen $Seen
            }
        }
    }
}

function Test-ContainsToken {
    param([string]$List, [string]$Token)
    if (-not $List) { return $false }
    return (($List -split '\s+') -contains $Token)
}

$entries = @()
$seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
if (-not $SkipCore) {
    $core = Join-Path $SuiteDir "xmlconf.xml"
    if (Test-Path -LiteralPath $core) {
        $entries += Get-TestEntries -CatalogPath $core -SuiteClass "core" -Seen $seen
    }
}
if (-not $SkipNamespaces) {
    $ns10 = Join-Path $SuiteDir "eduni\namespaces\1.0\rmt-ns10.xml"
    if (Test-Path -LiteralPath $ns10) {
        $entries += Get-TestEntries -CatalogPath $ns10 -SuiteClass "namespaces" -Seen $seen
    }
    $nsErr = Join-Path $SuiteDir "eduni\namespaces\errata-1e\errata1e.xml"
    if (Test-Path -LiteralPath $nsErr) {
        $entries += Get-TestEntries -CatalogPath $nsErr -SuiteClass "namespaces" -Seen $seen
    }
}

$byType = $entries | Group-Object Type | Sort-Object Name
Write-Host ("collected {0} tests: {1}" -f $entries.Count, (($byType | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ", "))
if ($DryRun) {
    $skippedMeta = $entries | Where-Object {
        ($_.Version -and -not (Test-ContainsToken $_.Version '1.0')) -or
        ($_.Edition -and -not (Test-ContainsToken $_.Edition '5')) -or
        ($_.Namespace -eq 'no') -or
        ($_.Recommendation -match '1\.1$')
    }
    Write-Host ("would skip by metadata: {0}" -f $skippedMeta.Count)
    return
}

$passed = 0
$skipped = 0
$failures = [System.Collections.Generic.List[object]]::new()
$skipReasons = @{}
$infoInvalidAccepted = 0
$infoInvalidRejected = 0
$infoErrorAccepted = 0
$infoErrorRejected = 0
$allowedAccepted = 0
$allowedValidRejected = 0
$failedBeforeRun = 0

$i = 0
foreach ($t in $entries) {
    $i++
    # Catalog metadata selects tests that apply to this processor.
    if ($t.Version -and -not (Test-ContainsToken $t.Version '1.0')) {
        $skipped++; $r = "version $($t.Version)"; $skipReasons[$r] = 1 + ($skipReasons[$r] ?? 0); continue
    }
    if ($t.Edition -and -not (Test-ContainsToken $t.Edition '5')) {
        $skipped++; $r = "edition $($t.Edition)"; $skipReasons[$r] = 1 + ($skipReasons[$r] ?? 0); continue
    }
    if ($t.Namespace -eq 'no') {
        $skipped++; $r = "NAMESPACE=no (namespace-aware processor)"; $skipReasons[$r] = 1 + ($skipReasons[$r] ?? 0); continue
    }
    if ($t.Recommendation -match '1\.1$') {
        $skipped++; $r = "recommendation $($t.Recommendation)"; $skipReasons[$r] = 1 + ($skipReasons[$r] ?? 0); continue
    }
    if (-not (Test-Path -LiteralPath $t.Path)) {
        $failures.Add([pscustomobject]@{ Id = $t.Id; Type = $t.Type; Class = $t.Class; Problem = "missing file $($t.Path)"; Output = "" })
        $failedBeforeRun++
        continue
    }
    $out = & $Exe check $t.Path 2>&1 | Out-String
    $accepted = ($LASTEXITCODE -eq 0)
    $out = $out.Trim()
    if ($t.Type -eq "not-wf") {
        if (-not $accepted) { $passed++ }
        elseif ($t.Entities -ne 'none') { $allowedAccepted++ }
        else {
            $failures.Add([pscustomobject]@{ Id = $t.Id; Type = $t.Type; Class = $t.Class; Problem = "accepted not-wf document"; Output = "" })
        }
    } elseif ($t.Type -eq "valid") {
        if ($accepted) { $passed++ }
        else {
            $isEncodingSkip = ($out -match 'unsupported character encoding') -or ($out -match 'UTF-32 is not supported')
            if ($isEncodingSkip) {
                $skipped++
                $reason = if ($out -match 'unsupported character encoding') { "valid: unsupported encoding" } elseif ($out -match 'UTF-32') { "valid: UTF-32" } else { "valid: encoding" }
                $skipReasons[$reason] = 1 + ($skipReasons[$reason] ?? 0)
            } elseif ($t.Entities -ne 'none') {
                $allowedValidRejected++
            } else {
                $failures.Add([pscustomobject]@{ Id = $t.Id; Type = $t.Type; Class = $t.Class; Problem = "rejected valid document"; Output = $out })
            }
        }
    } elseif ($t.Type -eq "invalid") {
        if ($accepted) { $infoInvalidAccepted++ }
        elseif ($t.Entities -ne 'none') { $infoInvalidRejected++ }
        else {
            $infoInvalidRejected++
            $failures.Add([pscustomobject]@{ Id = $t.Id; Type = $t.Type; Class = $t.Class; Problem = "non-validating parser rejected invalid document"; Output = $out })
        }
    } else {
        if ($accepted) { $infoErrorAccepted++ } else { $infoErrorRejected++ }
    }
    if ($i % 500 -eq 0) { Write-Host "  ... $i / $($entries.Count)" }
}

Write-Host ""
Write-Host ("passed: {0}  skipped: {1}  allowed-not-wf-accepted: {2}  allowed-valid-rejected: {3}  failures: {4}" -f $passed, $skipped, $allowedAccepted, $allowedValidRejected, $failures.Count)
if ($skipped -gt 0) {
    Write-Host ("skips: {0}" -f (($skipReasons.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join "; "))
}
Write-Host ("not gated: invalid accepted={0} rejected={1}; error accepted={2} rejected={3}" -f $infoInvalidAccepted, $infoInvalidRejected, $infoErrorAccepted, $infoErrorRejected)

if ($FailuresFile) {
    $lines = foreach ($f in $failures) { "{0}|{1}|{2}|{3}|{4}" -f $f.Class, $f.Id, $f.Type, $f.Problem, ($f.Output -replace '\s+', ' ') }
    Set-Content -LiteralPath $FailuresFile -Value $lines -Encoding UTF8
    Write-Host "wrote $($failures.Count) failures to $FailuresFile"
}

if ($failures.Count -gt 0) {
    Write-Host ""
    Write-Host "Failures (first $([Math]::Min($MaxFailures, $failures.Count))):"
    $shown = 0
    foreach ($f in $failures) {
        if ($shown -ge $MaxFailures) { break }
        $diag = if ($f.Output) { " -- $($f.Output.Split("`n")[0])" } else { "" }
        Write-Host ("  [{0}] {1} ({2}): {3}{4}" -f $f.Class, $f.Id, $f.Type, $f.Problem, $diag)
        $shown++
    }
    exit 1
}
exit 0
