<#
Stops an upload or package build unless the commit is on main, the tree is clean and every named
workflow succeeded for that exact commit. Returns the commit's sha. Windows PowerShell 5.1 and later.

  powershell release/check_main_green.ps1 [-Repo owner/name] [-Sha <sha>] ci.yml [swift.yml ...]

The repo defaults to GITHUB_REPOSITORY and the commit to GITHUB_SHA, else HEAD. Needs gh signed in.
The newest run of a workflow decides. gh gets no --jq filter with quotes, since 5.1 drops them.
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
if ($inside) {
    $head = (git rev-parse HEAD).Trim()
    if (-not $Sha) { $Sha = $head }
    if ($Sha -ne $head) { throw "Refusing: the checkout is at $($head.Substring(0, 7)), not $($Sha.Substring(0, 7))." }
    if (git status --porcelain) { throw "Refusing: the working tree has changes, so the build would not be $($Sha.Substring(0, 7))." }
}
if (-not $Sha) { throw 'No commit: pass -Sha.' }
$short = $Sha.Substring(0, 7)

$state = (gh api "repos/$Repo/compare/main...$Sha" --jq .status | Out-String).Trim()
if ($state -ne 'identical' -and $state -ne 'behind') { throw "Refusing: $short is not on main ($state)." }

foreach ($name in $Workflow) {
    $runs = @((gh run list -R $Repo --workflow $name --commit $Sha --limit 1 --json 'status,conclusion' | Out-String) | ConvertFrom-Json)
    if (-not $runs) { throw "Refusing: $name has not run for $short." }
    if ($runs[0].status -ne 'completed' -or $runs[0].conclusion -ne 'success') {
        throw "Refusing: $name for $short is not green ($($runs[0].status) $($runs[0].conclusion))."
    }
}
Write-Host "$short is on main and its runs are green: $($Workflow -join ' ')"
$Sha
