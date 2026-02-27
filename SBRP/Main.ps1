# ==============================================================================
# Main.ps1 - SBRP Pipeline Entry Point
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Spring Boot Reconstructor Pipeline (SBRP) - Main Entry Point
    
.DESCRIPTION
    Transforms a Spring Boot "fat JAR" into a multi-module Gradle project.
    
    Usage:
        .\Main.ps1 -SourceJar "C:\path\to\application.jar"
        .\Main.ps1 -SourceJar "application.jar" -OutputDir "C:\output" -LogLevel "DEBUG"
    
.PARAMETER SourceJar
    Path to the Spring Boot JAR file to reconstruct.
    
.PARAMETER OutputDir
    Output directory for the generated Gradle project. Default: same directory as JAR.
    
.PARAMETER TempDir
    Temporary directory for intermediate files. Default: same directory as JAR.
    
.PARAMETER LogLevel
    Logging level: DEBUG, INFO, WARNING, ERROR. Default: INFO.
    
.PARAMETER ContinueFromContext
    Path to existing context.json to resume from. Optional.
    
.PARAMETER SkipSteps
    Array of step numbers to skip. Optional.
    
.EXAMPLE
    .\Main.ps1 -SourceJar "C:\jars\bpm-service.jar"
    
.EXAMPLE
    .\Main.ps1 -SourceJar "app.jar" -LogLevel DEBUG -SkipSteps @(5)
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SourceJar,
    
    [Parameter(Mandatory = $false)]
    [string]$OutputDir = "",
    
    [Parameter(Mandatory = $false)]
    [string]$TempDir = "",
    
    [Parameter(Mandatory = $false)]
    [ValidateSet("DEBUG", "INFO", "WARNING", "ERROR")]
    [string]$LogLevel = "INFO",
    
    [Parameter(Mandatory = $false)]
    [string]$ContinueFromContext = "",
    
    [Parameter(Mandatory = $false)]
    [array]$SkipSteps = @()
)

# ==============================================================================
# SCRIPT SETUP
# ==============================================================================

$ErrorActionPreference = "Stop"
$scriptStartTime = Get-Date

# Get script directory
$scriptDir = $PSScriptRoot
if (-not $scriptDir) {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}

# Import utilities
. (Join-Path $scriptDir "Utils\Logger.ps1")
. (Join-Path $scriptDir "Utils\FileSystem.ps1")
. (Join-Path $scriptDir "Utils\Gradle.ps1")

# Import steps
. (Join-Path $scriptDir "Steps\Step0_Validation.ps1")
. (Join-Path $scriptDir "Steps\Step1_Discovery.ps1")
. (Join-Path $scriptDir "Steps\Step2_Classification.ps1")
. (Join-Path $scriptDir "Steps\Step3_Decompilation.ps1")
. (Join-Path $scriptDir "Steps\Step4_Assembly.ps1")
. (Join-Path $scriptDir "Steps\Step5_Fixer.ps1")
. (Join-Path $scriptDir "Steps\Step6_DependencyResolver.ps1")

# ==============================================================================
# BANNER
# ==============================================================================

function Show-Banner {
    Write-Host ""
    Write-Host "==============================================" -ForegroundColor Cyan
    Write-Host "  Spring Boot Reconstructor Pipeline (SBRP)" -ForegroundColor Cyan
    Write-Host "  Version: 2.3" -ForegroundColor Cyan
    Write-Host "  PowerShell: $($PSVersionTable.PSVersion)" -ForegroundColor Gray
    Write-Host "==============================================" -ForegroundColor Cyan
    Write-Host ""
}

# ==============================================================================
# MAIN EXECUTION
# ==============================================================================

Show-Banner

# Resolve SourceJar path
if (-not [System.IO.Path]::IsPathRooted($SourceJar)) {
    $SourceJar = Join-Path $PWD.Path $SourceJar
}

# Check if file exists
if (-not (Test-Path $SourceJar)) {
    Write-Host "ERROR: Source JAR not found: $SourceJar" -ForegroundColor Red
    exit 1
}

# Initialize logger
$sourceJarDir = Split-Path -Parent $SourceJar
$logPath = if ($TempDir) { Join-Path $TempDir "logs" } else { Join-Path $sourceJarDir "logs" }
Initialize-Logger -LogPath $logPath -LogLevel $LogLevel | Out-Null

$logger = New-LoggerContext -Context "Main"

Log-Info $logger "Source JAR: $SourceJar"
Log-Info $logger "Output Dir: $(if ($OutputDir) { $OutputDir } else { '<default>' })"
Log-Info $logger "Log Level: $LogLevel"

if (@($SkipSteps).Count -gt 0) {
    Log-Info $logger "Skip Steps: $($SkipSteps -join ', ')"
}

# Context variable
$context = $null
$stepResults = @{}

# ==========================================================================
# STEP 0: Validation
# ==========================================================================

if ($SkipSteps -notcontains 0) {
    Log-Separator $logger "Step 0"
    
    try {
        $step0Result = Invoke-Step0Validation -SourceJar $SourceJar -OutputDir $OutputDir -TempDir $TempDir
        
        if (-not $step0Result.Success) {
            Log-Error $logger "Step 0 failed. Aborting pipeline."
            exit 1
        }
        
        $context = $step0Result.Context
        $stepResults["Step0"] = $step0Result.Result
        
    } catch {
        Log-Error $logger "Step 0 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        exit 1
    }
} else {
    Log-Warning $logger "Skipping Step 0"
    
    # Load context from file if provided
    if ($ContinueFromContext -and (Test-Path $ContinueFromContext)) {
        $json = Get-Content -Path $ContinueFromContext -Raw
        $context = $json | ConvertFrom-Json
        $context = ConvertTo-Hashtable -Object $context
    }
}

# ==========================================================================
# STEP 1: Discovery
# ==========================================================================

if ($SkipSteps -notcontains 1) {
    Log-Separator $logger "Step 1"
    
    try {
        $step1Result = Invoke-Step1Discovery -Context $context
        
        if (-not $step1Result.Success) {
            Log-Error $logger "Step 1 failed. Aborting pipeline."
            exit 1
        }
        
        $stepResults["Step1"] = $step1Result
        
    } catch {
        Log-Error $logger "Step 1 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        exit 1
    }
} else {
    Log-Warning $logger "Skipping Step 1"
}

# ==========================================================================
# STEP 2: Classification
# ==========================================================================

if ($SkipSteps -notcontains 2) {
    Log-Separator $logger "Step 2"
    
    try {
        $step2Result = Invoke-Step2Classification -Context $context
        
        if (-not $step2Result.Success) {
            Log-Error $logger "Step 2 failed. Aborting pipeline."
            exit 1
        }
        
        $stepResults["Step2"] = $step2Result
        
    } catch {
        Log-Error $logger "Step 2 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        exit 1
    }
} else {
    Log-Warning $logger "Skipping Step 2"
}

# ==========================================================================
# STEP 3: Decompilation
# ==========================================================================

if ($SkipSteps -notcontains 3) {
    Log-Separator $logger "Step 3"
    
    try {
        $step3Result = Invoke-Step3Decompilation -Context $context
        
        if (-not $step3Result.Success) {
            Log-Error $logger "Step 3 failed. Aborting pipeline."
            exit 1
        }
        
        $stepResults["Step3"] = $step3Result
        
    } catch {
        Log-Error $logger "Step 3 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        exit 1
    }
} else {
    Log-Warning $logger "Skipping Step 3"
}

# ==========================================================================
# STEP 4: Assembly
# ==========================================================================

if ($SkipSteps -notcontains 4) {
    Log-Separator $logger "Step 4"
    
    try {
        $step4Result = Invoke-Step4Assembly -Context $context
        
        if (-not $step4Result.Success) {
            Log-Error $logger "Step 4 failed. Aborting pipeline."
            exit 1
        }
        
        $stepResults["Step4"] = $step4Result
        
    } catch {
        Log-Error $logger "Step 4 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        exit 1
    }
} else {
    Log-Warning $logger "Skipping Step 4"
}

# ==========================================================================
# STEP 5: Fixer
# ==========================================================================

if ($SkipSteps -notcontains 5) {
    Log-Separator $logger "Step 5"
    
    try {
        $step5Result = Invoke-Step5Fixer -Context $context
        
        if (-not $step5Result.Success) {
            Log-Warning $logger "Step 5 completed with warnings."
        }
        
        $stepResults["Step5"] = $step5Result
        
    } catch {
        Log-Error $logger "Step 5 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        # Continue even if Fixer fails
    }
} else {
    Log-Warning $logger "Skipping Step 5"
}

# ==========================================================================
# STEP 6: Dependency Resolution
# ==========================================================================

if ($SkipSteps -notcontains 6) {
    Log-Separator $logger "Step 6"
    
    try {
        $step6Result = Invoke-Step6DependencyResolver -Context $context
        
        if (-not $step6Result.Success) {
            Log-Warning $logger "Step 6 completed with warnings."
        }
        
        $stepResults["Step6"] = $step6Result
        
    } catch {
        Log-Error $logger "Step 6 exception: $($_.Exception.Message)"
        Log-Error $logger $_.ScriptStackTrace
        # Continue even if Dependency Resolver has issues
    }
} else {
    Log-Warning $logger "Skipping Step 6"
}

# ==============================================================================
# FINAL SUMMARY
# ==============================================================================

$scriptEndTime = Get-Date
$duration = $scriptEndTime - $scriptStartTime

Log-Separator $logger "COMPLETED"

Log-Info $logger "Pipeline completed successfully!"
Log-Info $logger ""
Log-Info $logger "Summary:"
Log-Info $logger "  Input:      $($context.paths.sourceJar)"
Log-Info $logger "  Output:     $($context.paths.outputRoot)"
Log-Info $logger "  Duration:   $($duration.ToString('hh\:mm\:ss'))"
Log-Info $logger ""
Log-Info $logger "Project Structure:"
Log-Info $logger "  Project Name:    $($context.project.name)"
Log-Info $logger "  Base Package:    $($context.project.basePackage)"
Log-Info $logger "  Modules:         $(@($context.modules).Count)"
Log-Info $logger ""

if (@($context.libraries).Count -gt 0) {
    $internalCount = @($context.libraries | Where-Object { $_.status -eq "internal" }).Count
    $binaryCount = @($context.libraries | Where-Object { $_.status -eq "binary-library" }).Count
    
    Log-Info $logger "Libraries:"
    Log-Info $logger "  Internal:        $internalCount"
    Log-Info $logger "  Binary:          $binaryCount"
    Log-Info $logger ""
}

Log-Info $logger "Next Steps:"
Log-Info $logger "  1. Review the generated project at: $($context.paths.outputRoot)"
Log-Info $logger "  2. Open in IntelliJ IDEA or your preferred IDE"
Log-Info $logger "  3. Run 'gradlew build' to compile the project"
Log-Info $logger "  4. Review flagged files in the fix report"
Log-Info $logger ""

if (@($stepResults["Step6"].CyclesDetected).Count -gt 0) {
    Log-Warning $logger "Cyclic dependencies detected - manual refactoring may be required"
}

Log-Separator $logger

# Return final context
return @{
    Success = $true
    Context = $context
    StepResults = $stepResults
    Duration = $duration
}
