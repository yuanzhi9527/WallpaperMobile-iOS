# Push this folder to a GitHub repository so the macOS runner can build it.
#
# Usage (PowerShell, from the wallpapermobile-ios folder):
#   .\Tools\windows\push-to-github.ps1 -RepoUrl https://github.com/<you>/<repo>.git
#
# Requires git for Windows (already installed by the project setup).

param(
    [Parameter(Mandatory = $true)]
    [string]$RepoUrl,
    [string]$Message = "WallpaperMobile iOS port"
)

$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $root

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "git not found. Install it from https://git-scm.com/download/win and retry." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path (Join-Path $root ".github\workflows\build-ios.yml"))) {
    Write-Host "Missing .github\workflows\build-ios.yml - copy the whole folder, including hidden .github, not just the visible files." -ForegroundColor Red
    exit 1
}

$required = @(
    "WallpaperMobile.xcodeproj\project.pbxproj",
    "WallpaperMobile\Info.plist",
    "Tools\generate_project.py"
)
foreach ($item in $required) {
    if (-not (Test-Path (Join-Path $root $item))) {
        Write-Host "Missing $item" -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path (Join-Path $root ".git"))) {
    Write-Host "==> git init"
    git init | Out-Host
    git branch -M main | Out-Host
}

Write-Host "==> staging files"
git add -A | Out-Host

Write-Host "==> commit"
git -c user.name="WallpaperMobile" -c user.email="wallpapermobile@example.invalid" commit -m $Message | Out-Host

$hasOrigin = (git remote) -contains "origin"
if (-not $hasOrigin) {
    Write-Host "==> adding origin"
    git remote add origin $RepoUrl | Out-Host
} else {
    Write-Host "==> updating origin"
    git remote set-url origin $RepoUrl | Out-Host
}

Write-Host "==> push"
git push -u origin main | Out-Host

Write-Host ""
Write-Host "Pushed. Next steps:" -ForegroundColor Green
Write-Host "  1. Open the repository on GitHub -> Actions -> build-ios -> Run workflow"
Write-Host "  2. Wait for the green build, then download artifact 'WallpaperMobile-unsigned'"
Write-Host "  3. Sign the .ipa with Sideloadly on Windows (free Apple ID is fine)"
Write-Host "  Details: Docs/07-build-without-mac.md"