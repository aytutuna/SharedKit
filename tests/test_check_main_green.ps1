# Runs the PowerShell main guard against a fake gh function and a throwaway git repo.
#   powershell tests/test_check_main_green.ps1
$ErrorActionPreference = 'Stop'
$env:GITHUB_SHA = $null; $env:GITHUB_REPOSITORY = $null
$guard = Join-Path (Split-Path $PSScriptRoot) 'release/check_main_green.ps1'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('guard-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $tmp | Out-Null
$global:log = @()
$global:compare = 'identical'
$global:runs = @{}

# A function shadows the executable; calls with any other shape throw.
function gh {
    $global:log += ($args -join ' ')
    if ($args[0] -eq 'api') {
        if ($args.Count -ne 4 -or $args[2] -ne '--jq' -or $args[3] -ne '.status' -or $args[1] -notlike 'repos/o/r/compare/main...*') { throw "fake gh: bad api call: $args" }
        return $global:compare
    }
    if ($args[0] -eq 'run' -and $args[1] -eq 'list') {
        $want = "run list -R o/r --workflow $($args[5]) --commit $($args[7]) --event $($args[9]) --limit 1 --json status,conclusion,createdAt"
        if (($args -join ' ') -ne $want) { throw "fake gh: bad run list: $args" }
        if ($global:runs.ContainsKey("$($args[5])|$($args[9])")) { return $global:runs["$($args[5])|$($args[9])"] }
        return '[]'
    }
    throw "fake gh: unexpected: $args"
}

Push-Location $tmp
git init -q repo; Set-Location repo
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
$sha = (git rev-parse HEAD).Trim()
$ok = '[{"conclusion":"success","createdAt":"2026-11-28T10:00:00Z","status":"completed"}]'
$fails = 0

function Check([string] $name, [scriptblock] $run, [string] $pattern) {
    $message = ''
    try { & $run | Out-Null } catch { $message = $_.Exception.Message }
    $good = if ($pattern) { $message -match $pattern } else { -not $message }
    if ($good) { Write-Host "ok   $name" } else { Write-Host "FAIL ${name}: '$message'"; $global:fails++ }
}

$global:compare = 'identical'; $global:runs = @{ 'ci.yml|push' = $ok }
Check 'green tip' { & $guard -Repo o/r -Sha $sha ci.yml } ''
Check 'compare args' { if (-not ($global:log -contains "api repos/o/r/compare/main...$sha --jq .status")) { throw 'compare call not seen' } } ''
$global:compare = 'behind'; $global:runs = @{ 'ci.yml|push' = $ok; 'swift.yml|push' = $ok }
Check 'two workflows' { & $guard -Repo o/r -Sha $sha ci.yml swift.yml } ''
Check 'returns sha' { if ((& $guard -Repo o/r -Sha $sha ci.yml | Select-Object -Last 1) -ne $sha) { throw 'wrong sha' } } ''
$global:compare = 'ahead'
Check 'not on main' { & $guard -Repo o/r ci.yml } 'not on main \(ahead\)'
$global:compare = 'identical'; $global:runs = @{}
Check 'never ran' { & $guard -Repo o/r ci.yml } 'has not run'
$global:runs = @{ 'ci.yml|push' = '[{"conclusion":"failure","createdAt":"2026-11-28T10:00:00Z","status":"completed"}]' }
Check 'failed' { & $guard -Repo o/r ci.yml } 'not green \(completed failure\)'
$global:runs = @{ 'ci.yml|push' = '[{"conclusion":null,"createdAt":"2026-11-28T10:00:00Z","status":"in_progress"}]' }
Check 'running' { & $guard -Repo o/r ci.yml } 'not green \(in_progress'
$global:runs = @{ 'ci.yml|push' = $ok; 'swift.yml|push' = '[{"conclusion":"cancelled","createdAt":"2026-11-28T10:00:00Z","status":"completed"}]' }
Check 'second fails' { & $guard -Repo o/r ci.yml swift.yml } 'swift.yml for .* not green'
$global:runs = @{ 'ci.yml|push' = $ok }
Check 'other sha' { & $guard -Repo o/r -Sha 0123456789abcdef ci.yml } 'checkout is at'
'x' | Set-Content untracked.txt
Check 'dirty tree' { & $guard -Repo o/r ci.yml } 'working tree has changes'
Remove-Item untracked.txt
Set-Location $tmp; New-Item -ItemType Directory plain | Out-Null; Set-Location plain
Check 'outside git' { & $guard -Repo o/r -Sha $sha ci.yml } 'not inside a git checkout'
Set-Location (Join-Path $tmp 'repo')
$global:runs = @{ 'ci.yml|push' = '[{"conclusion":"failure","createdAt":"2026-11-28T10:00:00Z","status":"completed"}]'; 'ci.yml|workflow_dispatch' = '[{"conclusion":"success","createdAt":"2026-11-28T11:00:00Z","status":"completed"}]' }
Check 'newer dispatch passes' { & $guard -Repo o/r ci.yml } ''
$global:runs = @{ 'ci.yml|push' = $ok; 'ci.yml|workflow_dispatch' = '[{"conclusion":"failure","createdAt":"2026-11-28T11:00:00Z","status":"completed"}]' }
Check 'newer dispatch fails' { & $guard -Repo o/r ci.yml } 'not green'
$global:runs = @{ 'ci.yml|push' = '[{"conclusion":"failure","createdAt":"2026-11-28T11:00:00Z","status":"completed"}]'; 'ci.yml|workflow_dispatch' = $ok }
Check 'newer push fails' { & $guard -Repo o/r ci.yml } 'not green'

Pop-Location
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($fails) { Write-Host "$fails failed"; exit 1 } else { Write-Host 'all passed'; exit 0 }
