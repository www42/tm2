# Documentation
# https://learn.microsoft.com/en-us/windows/package-manager/


# Update Winget
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/microsoft/winget-cli/releases/latest'
$latest = $release.tag_name.TrimStart('v') 

$installed = (winget --version).TrimStart('v')
"installed: $installed `nlatest   : $latest"

winget upgrade --id Microsoft.AppInstaller --exact

# Basic information
winget --info
winget source list


# Search for packages in the source paths
winget search claude
winget search --id Anthropic.ClaudeCode
winget show --id Anthropic.ClaudeCode

# List packages currently installed
winget list --source winget


# Install packages
$packages = @(
    "Git.Git",
    "GitHub.cli"
)
foreach ($pkg in $packages) {
    Write-Host "Installing $pkg ..." -ForegroundColor Cyan
    winget install --id $pkg --exact --silent --accept-package-agreements --accept-source-agreements
}

# Uninstall packages
$packages = @(
    "Pulumi.Pulumi",
    "Microsoft.VisualStudio.2022.Community"
)
foreach ($pkg in $packages) {
    Write-Host "Uninstalling $pkg ..." -ForegroundColor Cyan
    winget uninstall --id $pkg --exact
}
