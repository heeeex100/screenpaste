# Launch the WPF prototype with a .NET 10 SDK on PATH or in the local prototype cache.
[CmdletBinding()]
param([string]$DotNetPath)

$ErrorActionPreference = 'Stop'
if (-not $DotNetPath) {
    $command = Get-Command dotnet.exe -ErrorAction SilentlyContinue
    if ($command -and ((& $command.Source --list-sdks) -match '^10\.')) {
        $DotNetPath = $command.Source
    } else {
        $cache = [IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'), 'Temp')
        $path = Join-Path $cache 'screenpaste-sdk-parts-10.0.404\sdk\dotnet.exe'
        if (Test-Path -LiteralPath $path) {
            $DotNetPath = $path
        }
    }
}
if (-not $DotNetPath) {
    throw 'Install the Windows x64 .NET 10 SDK or supply -DotNetPath with the path to its dotnet.exe.'
}
$env:DOTNET_ROOT_X64 = Split-Path -Parent (Resolve-Path -LiteralPath $DotNetPath).Path
& $DotNetPath run --project (Join-Path $PSScriptRoot 'src\Desktop\Desktop.csproj')
exit $LASTEXITCODE
