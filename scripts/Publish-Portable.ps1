[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')]
    [string[]]$Architecture = @('x64', 'arm64'),
    [string]$DotNetPath,
    [string[]]$PackageSource,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repository 'src/Desktop/Desktop.csproj'
$distribution = if ($OutputDirectory) { $OutputDirectory } else { Join-Path $repository 'dist' }

if (-not $DotNetPath) {
    $dotnet = Get-Command dotnet.exe -ErrorAction SilentlyContinue
    if ($dotnet -and ((& $dotnet.Source --list-sdks) -match '^10\.')) {
        $DotNetPath = $dotnet.Source
    } else {
        $localTemp = Join-Path $env:USERPROFILE 'AppData/Local/Temp'
        $DotNetPath = Join-Path $localTemp 'screenpaste-sdk-parts-10.0.404/sdk/dotnet.exe'
    }
}
if (-not (Test-Path -LiteralPath $DotNetPath -PathType Leaf)) {
    throw 'Install the Windows .NET 10 SDK or supply -DotNetPath with the path to its dotnet.exe.'
}
$DotNetPath = (Resolve-Path -LiteralPath $DotNetPath).Path
$sdkVersion = & $DotNetPath --version
if ($LASTEXITCODE -ne 0 -or $sdkVersion -notmatch '^10\.') {
    throw "Expected .NET SDK 10; selected SDK is '$sdkVersion'."
}
$sdkRoot = Split-Path -Parent $DotNetPath

function Get-PeMachine([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) {
            throw "Missing DOS signature in '$Path'."
        }
        $reader.BaseStream.Position = 0x3C
        $reader.BaseStream.Position = $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 0x00004550) {
            throw "Missing PE signature in '$Path'."
        }
        return $reader.ReadUInt16()
    } finally {
        $reader.Dispose()
    }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
New-Item -ItemType Directory -Path $distribution -Force | Out-Null
$distribution = (Resolve-Path -LiteralPath $distribution).Path
$stage = Join-Path $distribution ('.publish-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null

try {
    foreach ($arch in ($Architecture | Select-Object -Unique)) {
        $rid = 'win-' + $arch.ToLowerInvariant()
        $publish = Join-Path $stage $rid
        $build = Join-Path $stage ('build-' + $rid)
        $publishArgs = @(
            'publish', $project, '-c', 'Release', '-r', $rid, '--self-contained', 'true',
            '--artifacts-path', $build, '-o', $publish, '--nologo',
            '-p:PublishSingleFile=false', '-p:PublishTrimmed=false', '-p:DebugType=None'
        )
        foreach ($source in $PackageSource) {
            $publishArgs += @('--source', $source)
        }
        & $DotNetPath @publishArgs
        if ($LASTEXITCODE -ne 0) {
            throw "dotnet publish failed for $rid (exit $LASTEXITCODE)."
        }

        $expectedMachine = @{ x64 = 0x8664; arm64 = 0xAA64 }[$arch]
        foreach ($name in @('Capin.exe', 'coreclr.dll', 'hostfxr.dll', 'hostpolicy.dll', 'wpfgfx_cor3.dll')) {
            $machine = Get-PeMachine (Join-Path $publish $name)
            if ($machine -ne $expectedMachine) {
                throw "$name has an unexpected PE machine for ${rid}: $('0x{0:X4}' -f $machine)."
            }
        }
        $config = Get-Content -LiteralPath (Join-Path $publish 'Capin.runtimeconfig.json') -Raw | ConvertFrom-Json
        $frameworks = $config.runtimeOptions.includedFrameworks.name
        if ('Microsoft.NETCore.App' -notin $frameworks -or
            'Microsoft.WindowsDesktop.App' -notin $frameworks -or
            -not (Test-Path -LiteralPath (Join-Path $publish 'PresentationFramework.dll') -PathType Leaf)) {
            throw "The self-contained .NET and WPF runtime files for $rid are incomplete."
        }

        Copy-Item -LiteralPath (Join-Path $sdkRoot 'LICENSE.txt') -Destination (Join-Path $publish 'dotnet-LICENSE.txt')
        Copy-Item -LiteralPath (Join-Path $sdkRoot 'ThirdPartyNotices.txt') -Destination (Join-Path $publish 'dotnet-ThirdPartyNotices.txt')

        $zipName = "Screenpaste-$rid.zip"
        $tempZip = Join-Path $stage $zipName
        $outputZip = Join-Path $distribution $zipName
        [IO.Compression.ZipFile]::CreateFromDirectory($publish, $tempZip, [IO.Compression.CompressionLevel]::Optimal, $false)
        if ([IO.File]::Exists($outputZip)) {
            [IO.File]::Replace($tempZip, $outputZip, [NullString]::Value)
        } else {
            [IO.File]::Move($tempZip, $outputZip)
        }
        Write-Output $outputZip
    }
} finally {
    $resolvedStage = (Resolve-Path -LiteralPath $stage).Path
    if ((Split-Path -Parent $resolvedStage) -eq $distribution -and
        (Split-Path -Leaf $resolvedStage) -match '^\.publish-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolvedStage -Recurse -Force
    }
}
