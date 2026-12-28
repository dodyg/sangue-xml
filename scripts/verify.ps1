#requires -Version 7
<#
Runs the full local verification for sangue-xml.

  pwsh -File scripts/verify.ps1
  pwsh -File scripts/verify.ps1 -SkipSuite
  pwsh -File scripts/verify.ps1 -SuiteDir C:\path\to\xmlconf

Steps: blood check, blood lint, blood test, build the CLI, run the W3C XML
conformance suite (unless -SkipSuite), and run a short benchmark when the
reference benchmark file is available.
#>
param(
    [string]$Exe = ".\sangue-xml.exe",
    [string]$SuiteDir = "",
    [string]$BenchFile = "",
    [switch]$SkipSuite,
    [switch]$SkipBench
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    function Invoke-Gate {
        param([string]$Label, [string[]]$BloodArgs)
        Write-Host "== $Label"
        & blood @BloodArgs
        if ($LASTEXITCODE -ne 0) {
            throw "$Label failed (exit $LASTEXITCODE)"
        }
    }

    Invoke-Gate "check" @("check")
    Invoke-Gate "lint" @("lint")
    Invoke-Gate "test" @("test")
    Invoke-Gate "build" @("build", "sangue.xml.cli.main", "-o", $Exe)

    if (-not $SkipSuite) {
        Write-Host "== W3C XML conformance suite"
        $suiteScript = Join-Path $PSScriptRoot "run-w3c-suite.ps1"
        if ($SuiteDir) {
            & pwsh -NoProfile -File $suiteScript -Exe $Exe -SuiteDir $SuiteDir
        } else {
            & pwsh -NoProfile -File $suiteScript -Exe $Exe
        }
        if ($LASTEXITCODE -ne 0) {
            throw "W3C XML conformance suite failed (exit $LASTEXITCODE)"
        }
    }

    if (-not $SkipBench) {
        if (-not $BenchFile) {
            $BenchFile = Join-Path ([System.IO.Path]::GetTempPath()) "xml-reference\bench\large.xml"
        }
        if (Test-Path -LiteralPath $BenchFile) {
            Write-Host "== benchmark ($BenchFile, 3 iterations)"
            & $Exe bench $BenchFile 3
            if ($LASTEXITCODE -ne 0) {
                throw "benchmark failed (exit $LASTEXITCODE)"
            }
        } else {
            Write-Host "== benchmark skipped (reference benchmark file not found)"
        }
    }

    Write-Host "all verification steps passed"
} finally {
    Pop-Location
}
