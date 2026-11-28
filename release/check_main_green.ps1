<#
Stops an upload or package build unless the commit is on main, the tree is clean and every named
workflow succeeded for that exact commit. Returns the commit's sha. Windows PowerShell 5.1 and later.

  powershell release/check_main_green.ps1 [-Repo owner/name] [-Sha <sha>] ci.yml [swift.yml ...]

The repo defaults to GITHUB_REPOSITORY and the commit to GITHUB_SHA, else HEAD. Needs gh signed in.
Only push and workflow_dispatch runs count, and the newest decides. Must run inside the checkout.
gh gets no --jq filter with quotes, since 5.1 drops them.
#>
param(
    [string] $Repo = $env:GITHUB_REPOSITORY,
    [string] $Sha = $env:GITHUB_SHA,
    [Parameter(Mandatory, Position = 0, ValueFromRemainingArguments)] [string[]] $Workflow
)

$ErrorActionPreference = 'Stop'
if (-not $Repo) { throw 'No repository: pass -Repo owner/name.' }

# 5.1 turns a native command's stderr into a terminating error under Stop.
$ErrorActionPreference = 'Continue'
git rev-parse --is-inside-work-tree 2>$null | Out-Null
$inside = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
if (-not $inside) { throw 'Refusing: not inside a git checkout, so the tree cannot be checked.' }
$head = (git rev-parse HEAD).Trim()
if (-not $Sha) { $Sha = $head }
if ($Sha -ne $head) { throw "Refusing: the checkout is at $($head.Substring(0, 7)), not $($Sha.Substring(0, 7))." }
if (git status --porcelain) { throw "Refusing: the working tree has changes, so the build would not be $($Sha.Substring(0, 7))." }
$short = $Sha.Substring(0, 7)

$state = (gh api "repos/$Repo/compare/main...$Sha" --jq .status | Out-String).Trim()
if ($state -ne 'identical' -and $state -ne 'behind') { throw "Refusing: $short is not on main ($state)." }

foreach ($name in $Workflow) {
    $latest = $null
    foreach ($event in 'push', 'workflow_dispatch') {
        $runs = @((gh run list -R $Repo --workflow $name --commit $Sha --event $event --limit 1 --json 'status,conclusion,createdAt' | Out-String) | ConvertFrom-Json)
        if ($runs -and (-not $latest -or [datetime]$runs[0].createdAt -gt [datetime]$latest.createdAt)) { $latest = $runs[0] }
    }
    if (-not $latest) { throw "Refusing: $name has not run for $short." }
    if ($latest.status -ne 'completed' -or $latest.conclusion -ne 'success') {
        throw "Refusing: $name for $short is not green ($($latest.status) $($latest.conclusion))."
    }
}
Write-Host "$short is on main and its runs are green: $($Workflow -join ' ')"
$Sha
