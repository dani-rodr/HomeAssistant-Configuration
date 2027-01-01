# Examples
#     .\update.ps1 -StartFrom "kitchen-motion-sensor.yaml"
#     Compiles from "kitchen-motion-sensor.yaml" onward.

#     .\update.ps1 -File "pantry-smart-plug"
#     Compiles only the "pantry-smart-plug.yaml" file.

param(
    [string]$StartFrom = "",
    [string]$File = "",
    [string[]]$Includes = @(),
    [string[]]$Excludes = @()
)

$defaultExcludes = @('secrets.yaml', '*.base.yaml', 'CMakeConfigureLog.yaml', ".cz.yaml")
$Excludes += $defaultExcludes

function Get-FilteredYamlFiles {
    param(
        [string]$Path,
        [string[]]$Includes = @(),
        [string[]]$Excludes = @()
    )

    # Get all .yaml files recursively
    $files = Get-ChildItem -Path $Path -Recurse -Filter '*.yaml' | Where-Object { -not $_.PSIsContainer }

    $filteredFiles = $files | Where-Object {
        $file = $_

        # Check if the file matches any exclude pattern
        if ($Excludes.Count -gt 0 -and ($Excludes | Where-Object { $file.FullName -like $_ -or $file.Name -like $_ }).Count -gt 0) {
            return $false
        }

        # If includes are specified, the file must match at least one
        if ($Includes.Count -gt 0) {
            return ($Includes | Where-Object { $file.FullName -like $_ -or $file.Name -like $_ }).Count -gt 0
        }

        # No includes specified -> include by default
        return $true
    }

    return $filteredFiles
}

# --- Resolve Python path explicitly ---
$python = (Get-Command python).Source

# --- Check and update ESPHome ---
$installedVersion = (& $python -m pip show esphome | Select-String "^Version:").ToString().Split(':')[1].Trim()
Write-Host "Installed ESPHome version: $installedVersion"

# Get latest version from PyPI
$latestVersion = Invoke-RestMethod -Uri "https://pypi.org/pypi/esphome/json" | Select-Object -ExpandProperty info | Select-Object -ExpandProperty version
Write-Host "Latest ESPHome version: $latestVersion"

if ($installedVersion -ne $latestVersion) {
    Write-Host "Updating ESPHome..."
    & $python -m pip install --upgrade esphome
}
else {
    Write-Host "ESPHome is up to date."
}
# --- Compile YAML files ---
# Use the esphome folder if your YAMLs are inside it
$yamlDir = "$PSScriptRoot"
Set-Location $yamlDir

$yamlFiles = Get-FilteredYamlFiles -Path $yamlDir -Includes $Includes -Excludes $Excludes

if ($File -ne "") {
    $FileName = Split-Path $File -Leaf
    $yamlFiles = $yamlFiles | Where-Object { $_.Name -ieq $FileName -or $_.BaseName -ieq $FileName }
}
elseif ($StartFrom -ne "") {
    # Compile from a specific file onward
    $found = $false
    $yamlFiles = $yamlFiles | Where-Object {
        if (-not $found -and ($_.Name -ieq $StartFrom -or $_.BaseName -ieq $StartFrom)) { $found = $true }
        $found
    }
}

if ($yamlFiles.Count -eq 0) {
    Write-Host "No YAML files found in $yamlDir"
    exit 0
}

Write-Host "$($yamlFiles.Count) Files to be compiled:"
$yamlFiles | ForEach-Object { Write-Host " - $($_)" }

# Initialize a list to store results
$results = @()

# Sequential build (show live ESPHome logs)
foreach ($file in $yamlFiles) {
    Write-Host "[$($file)] compiling..."

    # Build the command as an array of strings
    $cmd = @($python, "-m", "esphome", "run", $file, "--no-logs")

    # Call the command properly
    & $cmd[0] $cmd[1..($cmd.Count - 1)]

    if ($LASTEXITCODE -eq 0) {
        Write-Host "[$file] done"
        $results += [PSCustomObject]@{
            File   = $file
            Status = "Success"
        }
    }
    else {
        Write-Host "[$file] failed (exit code $LASTEXITCODE)"
        Write-Host "Command that was run:"
        Write-Host "    $($cmd -join ' ')"
        $results += [PSCustomObject]@{
            File   = $file
            Status = "Failed (exit code $LASTEXITCODE)"
        }
    }
}

# --- Summary ---
Write-Host ""
Write-Host "Compilation Summary:"
$results | ForEach-Object {
    Write-Host " - $($_.File): $($_.Status)"
}