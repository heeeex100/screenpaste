[CmdletBinding()]
param(
    [ValidateSet('x64','arm64')][string[]]$Architecture=@('x64','arm64'),
    [string]$Publisher='CN=DodoScreenTranslate',
    [version]$Version='1.0.0.0',
    [string]$CertificateThumbprint
)
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$dist=Join-Path $repo 'dist'
$kit=Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Directory |
    Where-Object { $_.Name -match '^10\.' -and (Test-Path (Join-Path $_.FullName 'x64/MakeAppx.exe')) } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$kit) {throw 'Install Windows SDK packaging tools.'}
$tools=Join-Path $kit.FullName 'x64'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
foreach ($arch in $Architecture) {
    $stage=Join-Path $dist ('.msix-'+[guid]::NewGuid().ToString('N'))
    $package=Join-Path $dist "Screenpaste-win-$arch.msix"
    $candidate=Join-Path $dist ('.candidate-'+[guid]::NewGuid().ToString('N')+'.msix')
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $dist "Screenpaste-win-$arch.zip"),$stage)
        if (!(Test-Path -LiteralPath (Join-Path $stage 'Capin.exe') -PathType Leaf)) {
            throw "Portable archive for $arch does not contain Capin.exe. Rebuild it with Publish-Portable.ps1."
        }
        $assets=New-Item -ItemType Directory -Path (Join-Path $stage 'Assets')
        foreach ($size in 44,50,150) {
            $bitmap=[Drawing.Bitmap]::new($size,$size)
            $graphics=[Drawing.Graphics]::FromImage($bitmap)
            $pen=[Drawing.Pen]::new([Drawing.Color]::White,[single]($size/16))
            try {
                $graphics.SmoothingMode='AntiAlias'
                $graphics.Clear([Drawing.Color]::FromArgb(36,98,77))
                $graphics.DrawRectangle($pen,[single]($size*.19),[single]($size*.24),[single]($size*.62),[single]($size*.52))
                $graphics.DrawLine($pen,[single]($size*.33),[single]($size*.44),[single]($size*.67),[single]($size*.44))
                $graphics.DrawLine($pen,[single]($size*.33),[single]($size*.58),[single]($size*.54),[single]($size*.58))
                $bitmap.Save((Join-Path $assets.FullName "Logo$size.png"),[Drawing.Imaging.ImageFormat]::Png)
            } finally {$pen.Dispose();$graphics.Dispose();$bitmap.Dispose()}
        }
        $publisherXml=[Security.SecurityElement]::Escape($Publisher)
        $manifest=@"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10" xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities" IgnorableNamespaces="uap rescap">
  <Identity Name="DodoScreenTranslate" Publisher="$publisherXml" Version="$Version" ProcessorArchitecture="$arch"/>
  <Properties><DisplayName>Capin</DisplayName><PublisherDisplayName>DodoScreenTranslate</PublisherDisplayName><Logo>Assets\Logo50.png</Logo></Properties>
  <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0" MaxVersionTested="10.0.26100.0"/></Dependencies>
  <Resources><Resource Language="zh-CN"/></Resources>
  <Applications><Application Id="Dodo" Executable="Capin.exe" EntryPoint="Windows.FullTrustApplication"><uap:VisualElements DisplayName="Capin" Description="截图、贴图与翻译" BackgroundColor="#24624D" Square44x44Logo="Assets\Logo44.png" Square150x150Logo="Assets\Logo150.png"/></Application></Applications>
  <Capabilities><rescap:Capability Name="runFullTrust"/></Capabilities>
</Package>
"@
        [IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'),$manifest)
        & (Join-Path $tools 'MakeAppx.exe') pack /o /d $stage /p $candidate | Out-Null
        if ($LASTEXITCODE) {throw "MakeAppx failed for $arch"}
        if ($CertificateThumbprint) {
            & (Join-Path $tools 'signtool.exe') sign /fd SHA256 /sha1 $CertificateThumbprint $candidate
            if ($LASTEXITCODE) {throw "Signing failed for $arch"}
            & (Join-Path $tools 'signtool.exe') verify /pa $candidate
            if ($LASTEXITCODE) {throw "Signature verification failed for $arch"}
        }
        if ([IO.File]::Exists($package)) {
            [IO.File]::Replace($candidate,$package,[NullString]::Value)
        } else { [IO.File]::Move($candidate,$package) }
        Get-FileHash -LiteralPath $package
    } finally {
        if ([IO.File]::Exists($candidate)) { [IO.File]::Delete($candidate) }
        if (Test-Path -LiteralPath $stage) {
            $resolved=(Resolve-Path -LiteralPath $stage).Path
            if ((Split-Path $resolved -Parent) -eq (Resolve-Path $dist).Path -and (Split-Path $resolved -Leaf) -match '^\.msix-[0-9a-f]{32}$') {
                Remove-Item -Recurse -Force -LiteralPath $resolved
            }
        }
    }
}
