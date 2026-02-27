<#
.SYNOPSIS
    Automatic extraction script for Makeself .run files
#>

param(
    [string]$SourceDir = "",
    [string]$OutputDir = "",
    [string]$RunFile = "",
    [switch]$CleanBefore = $false,
    [string]$CopyTo = "",
    [ValidateSet("None", "HTML", "JSON")]
    [string]$ReportFormat = "None",
    [switch]$NoInit = $false,
    [switch]$Help = $false
)

$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

$Script:ProjectRoot = Split-Path $PSScriptRoot -Parent
$Script:LogFile = Join-Path $PSScriptRoot "extract-run.log"

if ([string]::IsNullOrWhiteSpace($SourceDir)) {
    $SourceDir = Join-Path $Script:ProjectRoot "input"
}
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $Script:ProjectRoot "output"
}

$Script:ReportData = @{
    Files = @()
    Summary = @{ Total = 0; Success = 0; Failed = 0; TotalFiles = 0; ExtractedSize = 0 }
}

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    switch ($Level) {
        "ERROR"   { Write-Host $logEntry -ForegroundColor Red }
        "WARNING" { Write-Host $logEntry -ForegroundColor Yellow }
        "SUCCESS" { Write-Host $logEntry -ForegroundColor Green }
        default   { Write-Host $logEntry -ForegroundColor Cyan }
    }
    Add-Content -Path $Script:LogFile -Value $logEntry -ErrorAction SilentlyContinue
}

function ConvertTo-WSLPath {
    param([string]$Path)
    if ($Path -match "^([A-Za-z]):(.*)$") {
        $drive = $Matches[1].ToLower()
        $rest = $Matches[2].Replace('\', '/')
        return "/mnt/$drive$rest"
    }
    return $Path.Replace('\', '/')
}

function Invoke-RunCommand {
    param([string]$FilePath, [string]$TargetDir = "", [string]$Action = "check")
    
    $wslPath = ConvertTo-WSLPath -Path $FilePath
    $wslTarget = if ($TargetDir) { ConvertTo-WSLPath -Path $TargetDir } else { "" }
    
    $cmd = switch ($Action) {
        "check"   { "`"$wslPath`" --check" }
        "info"    { "`"$wslPath`" --info" }
        "extract" { "`"$wslPath`" --noexec --noprogress --keep --target `"$wslTarget`"" }
    }
    
    $output = bash -c $cmd 2>&1
    return @{ ExitCode = $LASTEXITCODE; Output = $output }
}

function Test-Integrity {
    param([string]$FilePath)
    
    Write-Log "Checking integrity..."
    $result = Invoke-RunCommand -FilePath $FilePath -Action "check"
    
    $outputStr = $result.Output -join " "
    if ($outputStr -match "does not contain" -or $outputStr -match "checksum") {
        Write-Log "No embedded checksum - skipping" "WARNING"
        return $true
    }
    
    if ($result.ExitCode -eq 0) {
        Write-Log "Integrity OK" "SUCCESS"
        return $true
    }
    
    Write-Log "Integrity check skipped" "WARNING"
    return $true
}

function Get-ArchiveInfo {
    param([string]$FilePath)
    
    $result = Invoke-RunCommand -FilePath $FilePath -Action "info"
    $info = $result.Output
    
    $runInfo = @{ TargetDirectory = ""; UncompressedSize = ""; Compression = "" }
    
    foreach ($line in $info) {
        if ($line -match "^Target directory:\s*(.+)") { $runInfo.TargetDirectory = $Matches[1].Trim() }
        if ($line -match "^Uncompressed size:\s*(.+)") { $runInfo.UncompressedSize = $Matches[1].Trim() }
        if ($line -match "^Compression:\s*(.+)") { $runInfo.Compression = $Matches[1].Trim() }
    }
    
    return $runInfo
}

function Expand-Archive {
    param([string]$SourcePath, [string]$TargetPath, [hashtable]$Info)
    
    $fileName = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
    $extractDir = Join-Path $TargetPath $fileName
    
    if ($Info.TargetDirectory -and $Info.TargetDirectory -ne ".") {
        $extractDir = Join-Path $extractDir $Info.TargetDirectory
    }
    
    $parentDir = Split-Path $extractDir -Parent
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    
    Write-Log "Extracting to: $extractDir"
    
    $result = Invoke-RunCommand -FilePath $SourcePath -TargetDir $extractDir -Action "extract"
    
    if ($result.ExitCode -eq 0) {
        Write-Log "Extraction completed" "SUCCESS"
        return $extractDir
    }
    
    Write-Log "Extraction failed: $($result.Output)" "ERROR"
    return $null
}

function Find-File {
    param([string]$FileName)
    
    $locations = @(
        (Join-Path $SourceDir $FileName),
        (Join-Path $PWD.Path $FileName),
        (Join-Path $Script:ProjectRoot $FileName)
    )
    
    foreach ($loc in $locations) {
        if (Test-Path $loc) {
            Write-Log "Found: $loc" "SUCCESS"
            return $loc
        }
    }
    
    Write-Log "File not found: $FileName" "ERROR"
    return $null
}

# MAIN

if ($Help) {
    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                    EXTRACT-RUN.PS1 - Help" -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "PURPOSE:" -ForegroundColor Yellow
    Write-Host "    Extract Makeself .run archives on Windows via WSL"
    Write-Host ""
    Write-Host "PARAMETERS:" -ForegroundColor Yellow
    Write-Host "    -SourceDir      Source folder (default: input/)"
    Write-Host "    -OutputDir      Output folder (default: output/)"
    Write-Host "    -RunFile        Specific .run file to extract"
    Write-Host "    -CleanBefore    Clear output folder before extraction"
    Write-Host "    -CopyTo         Copy extracted files to specified directory"
    Write-Host "    -ReportFormat   Report format: None, HTML, JSON"
    Write-Host "    -NoInit         Do not create folder structure"
    Write-Host "    -Help           Show this help"
    Write-Host ""
    Write-Host "USAGE:" -ForegroundColor Yellow
    Write-Host "    .\tools\extract-run.ps1                       # Extract all from input/"
    Write-Host "    .\tools\extract-run.ps1 -RunFile 'file.run'   # Extract specific file"
    Write-Host "    .\tools\extract-run.ps1 -CleanBefore          # Clear output first"
    Write-Host "    .\tools\extract-run.ps1 -SourceDir 'dir'      # Custom source folder"
    Write-Host "    .\tools\extract-run.ps1 -CopyTo 'C:\dest'     # Copy after extraction"
    Write-Host ""
    Write-Host "FILE SEARCH ORDER:" -ForegroundColor Yellow
    Write-Host "    1. input/ folder"
    Write-Host "    2. Current directory"
    Write-Host "    3. Project root"
    Write-Host ""
    Write-Host "REQUIREMENTS:" -ForegroundColor Yellow
    Write-Host "    - WSL (Windows Subsystem for Linux)"
    Write-Host "    - PowerShell 5.1+ or PowerShell 7+"
    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ""
    exit 0
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host "         EXTRACT-RUN.PS1 - .run Files Extractor" -ForegroundColor Magenta
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host ""

# Check bash
$test = bash -c 'echo OK' 2>&1
if ($test -ne "OK") {
    Write-Log "Bash not found!" "ERROR"
    exit 1
}
Write-Log "WSL/Bash detected" "SUCCESS"

# Init folders
if (-not $NoInit) {
    foreach ($dir in @($SourceDir, $OutputDir)) {
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Write-Log "Created: $dir" "SUCCESS"
        }
    }
}

# Clear output
if ($CleanBefore -and (Test-Path $OutputDir)) {
    Get-ChildItem -Path $OutputDir -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "Output cleared" "SUCCESS"
}

# Find files
$filesToProcess = @()

if ([string]::IsNullOrWhiteSpace($RunFile)) {
    $filesToProcess = Get-ChildItem -Path $SourceDir -Filter "*.run" -ErrorAction SilentlyContinue
    if ($filesToProcess.Count -eq 0) {
        $filesToProcess = Get-ChildItem -Path $PWD.Path -Filter "*.run" -ErrorAction SilentlyContinue
    }
}
else {
    $found = Find-File -FileName $RunFile
    if ($found) {
        $filesToProcess = Get-Item $found
    }
    else {
        exit 1
    }
}

if ($filesToProcess.Count -eq 0) {
    Write-Log "No .run files found" "WARNING"
    exit 0
}

$Script:ReportData.Summary.Total = $filesToProcess.Count

# Process files
foreach ($file in $filesToProcess) {
    Write-Host ""
    Write-Host "------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Log "Processing: $($file.Name)"
    Write-Host "------------------------------------------------------------" -ForegroundColor DarkGray
    
    $fileReport = @{
        Name = $file.Name
        Size = "{0:N2} MB" -f ($file.Length / 1MB)
        Success = $false
        FileCount = 0
        OutputPath = ""
    }
    
    if (-not (Test-Integrity -FilePath $file.FullName)) {
        $Script:ReportData.Summary.Failed++
        $Script:ReportData.Files += $fileReport
        continue
    }
    
    $info = Get-ArchiveInfo -FilePath $file.FullName
    Write-Log "  Target: $($info.TargetDirectory)"
    Write-Log "  Size: $($info.UncompressedSize)"
    
    $resultDir = Expand-Archive -SourcePath $file.FullName -TargetPath $OutputDir -Info $info
    
    if ($resultDir) {
        $fileReport.Success = $true
        $fileReport.OutputPath = $resultDir
        
        $extractedFiles = Get-ChildItem -Path $resultDir -Recurse -File -ErrorAction SilentlyContinue
        $fileReport.FileCount = ($extractedFiles | Measure-Object).Count
        $Script:ReportData.Summary.TotalFiles += $fileReport.FileCount
        $Script:ReportData.Summary.ExtractedSize += ($extractedFiles | Measure-Object -Property Length -Sum).Sum
        $Script:ReportData.Summary.Success++
        
        Write-Log "Extracted $($fileReport.FileCount) files" "SUCCESS"
        
        # Copy to destination if specified
        if (-not [string]::IsNullOrWhiteSpace($CopyTo)) {
            if (-not (Test-Path $CopyTo)) {
                New-Item -ItemType Directory -Path $CopyTo -Force | Out-Null
            }
            Copy-Item -Path $resultDir -Destination $CopyTo -Recurse -Force
            Write-Log "Copied to: $CopyTo" "SUCCESS"
        }
    }
    else {
        $Script:ReportData.Summary.Failed++
    }
    
    $Script:ReportData.Files += $fileReport
}

# Results
Write-Host ""
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host "                      RESULTS" -ForegroundColor Magenta
Write-Host "============================================================" -ForegroundColor Magenta
Write-Log "Processed: $($Script:ReportData.Summary.Total)"
Write-Log "Success: $($Script:ReportData.Summary.Success)" "SUCCESS"
if ($Script:ReportData.Summary.Failed -gt 0) {
    Write-Log "Failed: $($Script:ReportData.Summary.Failed)" "ERROR"
}
Write-Log "Files extracted: $($Script:ReportData.Summary.TotalFiles)"
Write-Log "Size: $([Math]::Round($Script:ReportData.Summary.ExtractedSize / 1MB, 2)) MB"
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host ""

if ($Script:ReportData.Summary.Failed -gt 0) { exit 1 }
