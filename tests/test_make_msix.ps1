# Builds a fake app's staged package layout with make_msix.ps1 -StageOnly and checks the manifest.
#   powershell tests/test_make_msix.ps1
$ErrorActionPreference = 'Stop'
$env:GITHUB_ACTIONS = $null
$script = Join-Path (Split-Path $PSScriptRoot) 'release/make_msix.ps1'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('msix-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $tmp 'app'
$fails = 0

function New-File([string] $path, [string] $text = 'x') {
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    Set-Content -Path $path -Value $text -Encoding ASCII
}
function Check([string] $name, [scriptblock] $run, [string] $pattern) {
    $message = ''
    try { & $run | Out-Null } catch { $message = $_.Exception.Message }
    $good = if ($pattern) { $message -match $pattern } else { -not $message }
    if ($good) { Write-Host "ok   $name" } else { Write-Host "FAIL ${name}: '$message'"; $script:fails++ }
}

New-File (Join-Path $app 'windows/Directory.Build.props') '<Project><PropertyGroup><Version>1.2.3</Version></PropertyGroup></Project>'
New-File (Join-Path $app 'store/windows/Assets/logo.png')
New-File (Join-Path $app 'store/windows/Package.appxmanifest') @'
<Package>
  <Identity Name="PartnerCenterIdentityName" Publisher="CN=PartnerCenterPublisher" Version="1.0.0.0" ProcessorArchitecture="x64" />
  <Properties><PublisherDisplayName>PartnerCenterPublisherDisplayName</PublisherDisplayName></Properties>
  <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0" /></Dependencies>
  <Resources>
    <Resource Language="en-US" />
  </Resources>
</Package>
'@
New-File (Join-Path $app 'langs.txt') "en`nde"
foreach ($arch in 'x64', 'arm64') {
    $p = Join-Path $tmp "publish-$arch"
    New-File (Join-Path $p 'Fake.exe'); New-File (Join-Path $p 'Fake.dll'); New-File (Join-Path $p 'Fake.pdb')
    New-File (Join-Path $p 'de/Fake.resources.dll')
    New-File (Join-Path $p 'Fake.deps.json') ('{"libraries":{"runtimepack.Microsoft.NETCore.App.Runtime.win-' + $arch + '/9.0.1":{}}}')
    New-File (Join-Path $tmp "nuget/microsoft.netcore.app.runtime.win-$arch/9.0.1/THIRD-PARTY-NOTICES.TXT") 'notices'
}
New-File (Join-Path $tmp 'hook.ps1') 'param($Stage, $Arch, $Publish, $Root) Set-Content (Join-Path $Stage "hooked-$Arch.txt") "hi"; "noise"'
$env:NUGET_PACKAGES = Join-Path $tmp 'nuget'
$out = Join-Path $tmp 'out'
$common = @{ Name = 'Fake'; X64 = (Join-Path $tmp 'publish-x64'); Arm64 = (Join-Path $tmp 'publish-arm64'); Out = $out; Root = $app; StageOnly = $true }

Check 'stages both packages' {
    & $script @common -IdentityName Aytu.Fake -Publisher 'CN=ABC' -PublisherDisplayName Aytu -LanguagesFile langs.txt -ArmMinVersion 10.0.22000.0 -StageHook (Join-Path $tmp 'hook.ps1')
} ''
$x64 = Get-Content (Join-Path $out 'stage-x64/AppxManifest.xml') -Raw
$arm = Get-Content (Join-Path $out 'stage-arm64/AppxManifest.xml') -Raw
Check 'identity and version' { if ($x64 -notmatch 'Name="Aytu.Fake" Publisher="CN=ABC" Version="1.2.3.0" ProcessorArchitecture="x64"') { throw $x64 } } ''
Check 'display name' { if ($x64 -notmatch '>Aytu<') { throw $x64 } } ''
Check 'arm architecture and min version' { if ($arm -notmatch 'ProcessorArchitecture="arm64"' -or $arm -notmatch 'MinVersion="10.0.22000.0"' -or $x64 -notmatch 'MinVersion="10.0.19041.0"') { throw $arm } } ''
Check 'languages written' { if ($x64 -notmatch 'Language="en-US"' -or $x64 -notmatch 'Language="de"') { throw $x64 } } ''
Check 'hook ran' { if (-not (Test-Path (Join-Path $out 'stage-arm64/hooked-arm64.txt'))) { throw 'no file' } } ''
Check 'pdb dropped, assets and notices in' {
    foreach ($f in 'Fake.exe', 'Assets/logo.png', 'DOTNET-THIRD-PARTY-NOTICES.txt') { if (-not (Test-Path (Join-Path $out "stage-x64/$f"))) { throw "$f missing" } }
    if (Test-Path (Join-Path $out 'stage-x64/Fake.pdb')) { throw 'pdb kept' }
} ''
Check 'green check required' { & $script -Name Fake -X64 (Join-Path $tmp 'publish-x64') -Out $out -Root $app -IdentityName a -Publisher b -PublisherDisplayName c } 'GreenRepo'
Check 'identity required' { & $script @common } 'Give -IdentityName'
Check 'placeholders allowed' { & $script @common -AllowPlaceholders } ''
Check 'language folders must match' {
    New-File (Join-Path $app 'langs2.txt') "en`nde`nfr"
    & $script @common -AllowPlaceholders -LanguagesFile langs2.txt
} 'holds the languages'
$manifestPath = Join-Path $app 'store/windows/Package.appxmanifest'
$original = Get-Content $manifestPath -Raw
Set-Content $manifestPath ($original -replace '  </Resources>', "`t</Resources>") -Encoding ASCII
Check 'tab-indented Resources block' { & $script @common -AllowPlaceholders -LanguagesFile langs.txt } ''
Set-Content $manifestPath ($original -replace '(?s)<Resources>.*</Resources>', '') -Encoding ASCII
Check 'missing Resources block' { & $script @common -AllowPlaceholders -LanguagesFile langs.txt } 'no <Resources> block'
Set-Content $manifestPath ($original -replace '</Package>', '<X Name="PartnerCenterOther" /></Package>') -Encoding ASCII
Check 'leftover placeholder' { & $script @common -IdentityName a -Publisher b -PublisherDisplayName c } 'still holds PartnerCenter'
Set-Content $manifestPath $original -Encoding ASCII
Check 'exe required' { & $script -Name Other -X64 (Join-Path $tmp 'publish-x64') -Out $out -Root $app -AllowPlaceholders -StageOnly } 'Other.exe is not in'

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($fails) { Write-Host "$fails failed"; exit 1 } else { Write-Host 'all passed'; exit 0 }
