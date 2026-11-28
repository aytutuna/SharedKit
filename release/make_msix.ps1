<#
Packs self-contained publish folders as Store packages with the Windows SDK's tools and writes
<Name>_<version>.msixupload to -Out. With both folders the upload holds a bundle of the two packages,
with one just that package. Run it from the app's repo root, or pass -Root.

  powershell make_msix.ps1 -Name LazyPrint -X64 <folder> [-Arm64 <folder>] -Out <folder>
      [-IdentityName <name> -Publisher <CN=...> -PublisherDisplayName <text>] [-AllowPlaceholders]

The app needs <StoreDir>\Package.appxmanifest with Version="1.0.0.0", ProcessorArchitecture="x64" and the
placeholders PartnerCenterIdentityName, CN=PartnerCenterPublisher and PartnerCenterPublisherDisplayName,
plus <StoreDir>\Assets. The version comes from Version in -Props (default windows\Directory.Build.props)
or, with -VersionFile, from a text file. The identity values default to STORE_IDENTITY_NAME,
STORE_PUBLISHER and STORE_PUBLISHER_DISPLAY_NAME and are required unless -AllowPlaceholders is given,
which is enough to check that a package builds but not to submit it.

-StageHook <script> runs for each package as & hook -Stage <dir> -Arch <arch> -Publish <dir> -Root <dir>
before the manifest is written; it adds files or throws. -LanguagesFile lists the shipping languages
(en becomes en-US): the manifest's Resources are rewritten from it and the publish must hold exactly
those language folders. -ArmMinVersion raises the arm64 package's MinVersion. -GreenRepo and
-GreenWorkflows refuse to build unless the checkout is a clean, green main commit (skipped in GitHub
Actions), and the built dll must then say that commit in its product version. They are required
unless -AllowPlaceholders, -StageOnly or -SkipGreenCheck is given. -StageOnly stops after the staged
layout and manifest, without the SDK tools.
#>
param(
    [Parameter(Mandatory)] [string] $Name,
    [string] $X64,
    [string] $Arm64,
    [Parameter(Mandatory)] [string] $Out,
    [string] $IdentityName = $env:STORE_IDENTITY_NAME,
    [string] $Publisher = $env:STORE_PUBLISHER,
    [string] $PublisherDisplayName = $env:STORE_PUBLISHER_DISPLAY_NAME,
    [switch] $AllowPlaceholders,
    [string] $Root = (Get-Location).Path,
    [string] $StoreDir = (Join-Path 'store' 'windows'),
    [string] $Props = (Join-Path 'windows' 'Directory.Build.props'),
    [string] $VersionFile,
    [string] $StageHook,
    [string] $LanguagesFile,
    [string] $ArmMinVersion,
    [string] $GreenRepo,
    [string[]] $GreenWorkflows,
    [switch] $SkipGreenCheck,
    [switch] $StageOnly
)

$ErrorActionPreference = 'Stop'
$store = Join-Path $Root $StoreDir
if ($VersionFile) {
    $version = (Get-Content (Join-Path $Root $VersionFile) -Raw).Trim()
} else {
    $version = ([xml](Get-Content (Join-Path $Root $Props))).Project.PropertyGroup.Version
}
$packageVersion = (@($version.Split('.')) + @('0', '0', '0') | Select-Object -First 4) -join '.'

if (-not $AllowPlaceholders -and -not ($IdentityName -and $Publisher -and $PublisherDisplayName)) {
    throw 'Give -IdentityName, -Publisher and -PublisherDisplayName (or set STORE_IDENTITY_NAME, STORE_PUBLISHER and STORE_PUBLISHER_DISPLAY_NAME): they come from Partner Center, Product identity.'
}
if (-not ($X64 -or $Arm64)) { throw 'Give -X64, -Arm64 or both.' }
if (-not ($GreenRepo -and $GreenWorkflows) -and -not ($AllowPlaceholders -or $StageOnly -or $SkipGreenCheck -or $env:GITHUB_ACTIONS)) {
    throw 'Give -GreenRepo and -GreenWorkflows so a package is only built from a green main commit (or -SkipGreenCheck for a local trial).'
}

$sha = $null
if ($GreenWorkflows -and -not $env:GITHUB_ACTIONS) {
    Push-Location $Root
    try { $sha = & (Join-Path $PSScriptRoot 'check_main_green.ps1') -Repo $GreenRepo @GreenWorkflows | Select-Object -Last 1 }
    finally { Pop-Location }
}

function Find-SdkTool([string] $tool) {
    $kits = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\bin'
    $found = Get-ChildItem (Join-Path $kits "*\x64\$tool") -ErrorAction SilentlyContinue |
        Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
    if (-not $found) { throw "$tool is not in the Windows SDK under $kits" }
    $found.FullName
}

if (-not $StageOnly) {
    $makeappx = Find-SdkTool 'makeappx.exe'
    $makepri = Find-SdkTool 'makepri.exe'
}
$nuget = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
$work = Join-Path ([IO.Path]::GetTempPath()) ($Name.ToLower() + '-msix-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work, $Out -Force | Out-Null
$languages = @()
if ($LanguagesFile) { $languages = @(Get-Content (Join-Path $Root $LanguagesFile) | Where-Object { $_ }) }

function Invoke-Tool([string] $tool, [string[]] $arguments) {
    & $tool @arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $tool -Leaf) failed with exit code $LASTEXITCODE" }
}

# The folders that hold a satellite assembly, named by culture.
function Get-LanguageFolders([string] $folder) {
    @(Get-ChildItem $folder -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName '*.resources.dll') } |
        ForEach-Object Name | Sort-Object)
}

function New-Package([string] $publish, [string] $arch) {
    if (-not (Test-Path (Join-Path $publish "$Name.exe"))) { throw "$Name.exe is not in $publish" }
    if ($sha) {
        $built = (Get-Item (Join-Path $publish "$Name.dll")).VersionInfo.ProductVersion
        if (-not $built -or -not $built.EndsWith("+$sha")) { throw "$publish was not built at $($sha.Substring(0, 7)) (it says '$built'). Publish from this checkout first." }
    }
    if ($languages) {
        $folders = Get-LanguageFolders $publish
        $other = @($languages | Where-Object { $_ -ne 'en' } | Sort-Object)
        if (($folders -join ' ') -ne ($other -join ' ')) { throw "$publish holds the languages ($folders) but $LanguagesFile lists ($other)" }
    }
    $stage = Join-Path $work "stage-$arch"
    Copy-Item $publish $stage -Recurse
    Get-ChildItem $stage -Recurse -Include *.pdb, *.lib | Remove-Item -Force
    Copy-Item (Join-Path $store 'Assets') (Join-Path $stage 'Assets') -Recurse
    if ($StageHook) { & $StageHook -Stage $stage -Arch $arch -Publish $publish -Root $Root | Out-Null }

    # The runtime's own third-party notices, from the runtime pack named in the publish's deps.json.
    $deps = Get-Content (Join-Path $publish "$Name.deps.json") -Raw | ConvertFrom-Json
    $runtime = @($deps.libraries.PSObject.Properties.Name) | Where-Object { $_ -like "runtimepack.Microsoft.NETCore.App.Runtime.win-$arch/*" } | Select-Object -First 1
    if (-not $runtime) { throw "$Name.deps.json in $publish names no runtime pack for win-$arch" }
    $pack = Join-Path $nuget (Join-Path "microsoft.netcore.app.runtime.win-$arch" (Join-Path $runtime.Split('/')[1] 'THIRD-PARTY-NOTICES.TXT'))
    if (-not (Test-Path $pack)) { throw "$pack is missing" }
    Copy-Item $pack (Join-Path $stage 'DOTNET-THIRD-PARTY-NOTICES.txt')

    $manifest = Get-Content (Join-Path $store 'Package.appxmanifest') -Raw
    $identityVersion = '(?s)(<Identity\b[^>]*?\bVersion=")[^"]*(")'
    if ($manifest -notmatch $identityVersion) { throw 'Package.appxmanifest has no Version on its Identity element' }
    $manifest = $manifest -replace $identityVersion, "`${1}$packageVersion`${2}"
    $manifest = $manifest.Replace('ProcessorArchitecture="x64"', "ProcessorArchitecture=`"$arch`"")
    if ($ArmMinVersion -and $arch -eq 'arm64') { $manifest = [regex]::Replace($manifest, 'MinVersion="[^"]*"', "MinVersion=`"$ArmMinVersion`"") }
    if ($languages) {
        $resources = ($languages | ForEach-Object { "    <Resource Language=`"$(if ($_ -eq 'en') { 'en-US' } else { $_ })`" />" }) -join "`n"
        $pattern = '(?s)(<Resources>[ \t]*\r?\n).*?(\r?\n[ \t]*</Resources>)'
        if ($manifest -notmatch $pattern) { throw 'Package.appxmanifest has no <Resources> block to fill from the languages file' }
        $manifest = [regex]::Replace($manifest, $pattern, { param($m) $m.Groups[1].Value + $resources + $m.Groups[2].Value })
    }
    if ($IdentityName) { $manifest = $manifest.Replace('PartnerCenterIdentityName', $IdentityName) }
    if ($Publisher) { $manifest = $manifest.Replace('CN=PartnerCenterPublisher', $Publisher) }
    if ($PublisherDisplayName) { $manifest = $manifest.Replace('PartnerCenterPublisherDisplayName', $PublisherDisplayName) }
    if (-not $AllowPlaceholders -and $manifest -match 'PartnerCenter') { throw 'Package.appxmanifest still holds PartnerCenter placeholders after the identity values were filled in' }
    [IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, (New-Object Text.UTF8Encoding $false))
    if ($StageOnly) { return $stage }

    # The scale and target size variants of the logos are found through resources.pri. It is built from the
    # assets alone, so the runtime's files and its language folders are not indexed as resources.
    $index = Join-Path $work "index-$arch"
    New-Item -ItemType Directory -Path $index | Out-Null
    Copy-Item (Join-Path $stage 'Assets') (Join-Path $index 'Assets') -Recurse
    Copy-Item (Join-Path $stage 'AppxManifest.xml') $index
    $config = Join-Path $work "priconfig-$arch.xml"
    Invoke-Tool $makepri @('createconfig', '/cf', $config, '/dq', 'en-US', '/o')
    # One package: the config would otherwise split the PRI by language and scale into resource packs.
    $xml = [xml](Get-Content $config)
    if ($xml.resources.packaging) { [void]$xml.resources.RemoveChild($xml.resources.packaging); $xml.Save($config) }
    Invoke-Tool $makepri @('new', '/pr', $index, '/cf', $config, '/mn', (Join-Path $index 'AppxManifest.xml'), '/of', (Join-Path $stage 'resources.pri'), '/o')

    $msix = Join-Path $work "${Name}_${version}_$arch.msix"
    Invoke-Tool $makeappx @('pack', '/d', $stage, '/p', $msix, '/o')
    $msix
}

try {
    $packages = @()
    if ($X64) { $packages += New-Package $X64 'x64' }
    if ($Arm64) { $packages += New-Package $Arm64 'arm64' }
    if ($StageOnly) {
        foreach ($stage in $packages) { Copy-Item $stage $Out -Recurse -Force }
        Write-Host "staged in $Out"
        return
    }

    $upload = Join-Path $work 'upload'
    New-Item -ItemType Directory -Path $upload | Out-Null
    if ($packages.Count -eq 1) {
        Copy-Item $packages[0] $upload
    } else {
        $parts = Join-Path $work 'parts'
        New-Item -ItemType Directory -Path $parts | Out-Null
        Copy-Item $packages $parts
        Invoke-Tool $makeappx @('bundle', '/d', $parts, '/bv', $packageVersion, '/p', (Join-Path $upload "${Name}_$version.msixbundle"), '/o')
    }
    $zip = Join-Path $work "${Name}_$version.zip"
    Compress-Archive -Path (Join-Path $upload '*') -DestinationPath $zip
    $target = Join-Path $Out "${Name}_$version.msixupload"
    Move-Item $zip $target -Force
    Copy-Item $packages $Out -Force
    Write-Host "wrote $target"
} finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
