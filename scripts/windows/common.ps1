# Shared helpers. Dot-sourced by the other scripts:  . "$PSScriptRoot\common.ps1"
$ErrorActionPreference = "Stop"
Set-Location (Resolve-Path (Join-Path $PSScriptRoot "..\.."))   # always run from the repository root

# PowerShell does not stop when a native command (aws, kubectl, helm, terraform) fails, so every call goes through Run.
function Run {
    # Simple function on purpose: every token after the program name (including --flags) lands in $args unchanged.
    $exe  = $args[0]
    $rest = @()
    if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }
    & $exe @rest
    if ($LASTEXITCODE -ne 0) { throw "FAILED: $exe $($rest -join ' ')  (exit code $LASTEXITCODE)" }
}

# Reads one terraform output value as plain text (run from the repository root, terraform folder is .\terraform)
function Tf {
    param([Parameter(Mandatory)][string]$Name, [string]$Dir = "terraform")
    $v = & terraform "-chdir=$Dir" output -raw $Name
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($v)) { throw "terraform output '$Name' failed. Did you run: terraform -chdir=$Dir init -backend-config=environments/dev/backend.hcl ?" }
    return $v.Trim()
}

# Optional --version argument (empty list when the variable is not set)
function VersionArgs { param([string]$Version) if ($Version) { return @("--version", $Version) } else { return @() } }

function Write-Json {   # kubectl --patch-file avoids PowerShell's broken quoting of JSON on the command line
    param([string]$Json)
    $f = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($f, $Json)
    return $f
}
