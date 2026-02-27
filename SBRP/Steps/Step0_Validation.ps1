# ==============================================================================
# Step0_Validation.ps1 - Input Validation
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Validates input parameters and environment before pipeline execution.

.DESCRIPTION
    This step performs:
    - JAR file existence check
    - Java JDK availability check
    - Context initialization
    - Directory structure creation
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step0Validation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceJar,
        
        [Parameter(Mandatory = $false)]
        [string]$OutputDir = "",
        
        [Parameter(Mandatory = $false)]
        [string]$TempDir = "",
        
        [Parameter(Mandatory = $false)]
        [hashtable]$Context = $null
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    
    $logger = New-LoggerContext -Context "Step0"
    
    Log-StepStart $logger "Step0: Validation" "Validating input parameters and environment"
    
    $result = @{
        Success = $true
        JavaAvailable = $false
        JavaVersion = ""
        GradleAvailable = $false
        GradleVersion = ""
        DirectoriesCreated = @()
        Errors = @()
        Warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 1. Validate Source JAR
    # -------------------------------------------------------------------------
    Log-Info $logger "Validating source JAR..."
    
    # Resolve full path
    if (-not [System.IO.Path]::IsPathRooted($SourceJar)) {
        $SourceJar = (Resolve-Path $SourceJar -ErrorAction SilentlyContinue).Path
    }
    
    if (-not $SourceJar -or -not (Test-Path $SourceJar)) {
        Log-Error $logger "Source JAR not found: $SourceJar"
        $result.Success = $false
        $result.Errors += "Source JAR not found: $SourceJar"
        return $result
    }
    
    $jarInfo = Get-Item $SourceJar
    $jarSizeMB = [Math]::Round($jarInfo.Length / 1MB, 2)
    Log-Info $logger "Source JAR: $($jarInfo.FullName) ($jarSizeMB MB)"
    
    # Validate JAR format
    try {
        $jarBytes = [System.IO.File]::ReadAllBytes($SourceJar)
        $isZip = ($jarBytes[0] -eq 0x50 -and $jarBytes[1] -eq 0x4B)
        $isSpringBoot = $false
        
        if (-not $isZip) {
            # Search for embedded ZIP signature
            for ($i = 0; $i -lt [Math]::Min($jarBytes.Length, 10000); $i++) {
                if ($jarBytes[$i] -eq 0x50 -and $jarBytes[$i+1] -eq 0x4B) {
                    $isSpringBoot = $true
                    break
                }
            }
        }
        
        if ($isZip) {
            Log-Info $logger "JAR format: Standard JAR/ZIP"
        } elseif ($isSpringBoot) {
            Log-Info $logger "JAR format: Spring Boot executable JAR"
        } else {
            Log-Warning $logger "JAR format: Unknown - may not be a valid JAR"
            $result.Warnings += "Unknown JAR format"
        }
    } catch {
        Log-Warning $logger "Could not verify JAR format: $($_.Exception.Message)"
    }
    
    # -------------------------------------------------------------------------
    # 2. Check Java Availability
    # -------------------------------------------------------------------------
    Log-Info $logger "Checking Java installation..."
    
    try {
        $javaProcess = Start-Process -FilePath "java" -ArgumentList "-version" -Wait -PassThru -RedirectStandardOutput "$env:TEMP\java_version.txt" -RedirectStandardError "$env:TEMP\java_version_err.txt" -NoNewWindow
        
        $versionOutput = Get-Content "$env:TEMP\java_version_err.txt" -Raw -ErrorAction SilentlyContinue
        Remove-Item "$env:TEMP\java_version.txt", "$env:TEMP\java_version_err.txt" -Force -ErrorAction SilentlyContinue
        
        if ($versionOutput -match 'version "([^"]+)"') {
            $javaVersionRaw = $matches[1]
            $result.JavaAvailable = $true
            $result.JavaVersion = $javaVersionRaw
            
            # Validate Java version (need at least 1.8)
            $majorVer = 8
            if ($javaVersionRaw -match '1\.(\d+)') {
                $majorVer = [int]$matches[1]
            } elseif ($javaVersionRaw -match '^(\d+)') {
                $majorVer = [int]$matches[1]
            }
            
            if ($majorVer -lt 8) {
                Log-Error $logger "Java 8 or higher is required. Found: $javaVersionRaw"
                $result.Success = $false
                $result.Errors += "Java version too old: $javaVersionRaw"
                return $result
            }
            
            Log-Info $logger "Java found: version $javaVersionRaw (runtime for decompiler)"
        }
        
        # NOTE: Java version for generated project is determined in Step1 from:
        # 1. Build-Jdk in MANIFEST.MF (with CAP based on Spring Boot compatibility)
        # 2. MaxJava from Spring Boot version
        # 3. Fallback: 1.8
        # javaVersion will be set to empty string in context initialization below
        
    } catch {
        Log-Error $logger "Java not found in PATH. Please install Java 8 or higher."
        $result.Success = $false
        $result.Errors += "Java not found in PATH"
        return $result
    }
    
    # -------------------------------------------------------------------------
    # 3. Check Gradle Availability (Optional)
    # -------------------------------------------------------------------------
    Log-Info $logger "Checking Gradle installation (optional)..."
    
    try {
        $gradleProcess = Start-Process -FilePath "gradle" -ArgumentList "-version" -Wait -PassThru -RedirectStandardOutput "$env:TEMP\gradle_version.txt" -NoNewWindow
        $gradleOutput = Get-Content "$env:TEMP\gradle_version.txt" -Raw -ErrorAction SilentlyContinue
        Remove-Item "$env:TEMP\gradle_version.txt" -Force -ErrorAction SilentlyContinue
        
        if ($gradleOutput -match 'Gradle\s+(\d+\.\d+(?:\.\d+)?)') {
            $gradleVersion = $matches[1]
            $result.GradleAvailable = $true
            $result.GradleVersion = $gradleVersion
            Log-Info $logger "Gradle found: version $gradleVersion"
        }
    } catch {
        Log-Warning $logger "Gradle not found. Gradle wrapper will be generated."
        $result.Warnings += "Gradle not found - wrapper will be generated"
    }
    
    # -------------------------------------------------------------------------
    # 4. Initialize Context
    # -------------------------------------------------------------------------
    Log-Info $logger "Initializing pipeline context..."
    
    $jarName = [System.IO.Path]::GetFileNameWithoutExtension($SourceJar)
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    
    if (-not $OutputDir) {
        $OutputDir = Join-Path (Split-Path -Parent $SourceJar) "output"
    }
    
    if (-not $TempDir) {
        $TempDir = Join-Path (Split-Path -Parent $SourceJar) "temp"
    }
    
    $tempRoot = Join-Path $TempDir "temp_$($jarName)_$timestamp"
    $outputRoot = Join-Path $OutputDir $jarName
    
    $newContext = @{
        meta = @{
            pipelineVersion = "2.3"
            createdAt = (Get-Date -Format "yyyy-MM-ddTHH:mm:ss")
            status = "Initialized"
            currentStep = 0
        }
        project = @{
            name = $jarName
            version = "0.0.1-SNAPSHOT"
            basePackage = ""
            mainClass = ""
            bootVersion = ""
            javaVersion = ""  # Will be determined in Step1 from MANIFEST.MF
        }
        paths = @{
            sourceJar = $SourceJar
            tempRoot = $tempRoot
            extractedPath = Join-Path $tempRoot "extracted"
            decompiledRoot = Join-Path $tempRoot "decompiled"
            outputRoot = $outputRoot
        }
        libraries = @()
        modules = @()
        build = @{
            gradleVersion = "7.6.3"
            dependencyManagementVersion = "1.1.4"
            springBootVersion = "2.7.0"
            extraDependencies = @()
        }
        errors = @()
        warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 5. Create Directory Structure
    # -------------------------------------------------------------------------
    Log-Info $logger "Creating directory structure..."
    
    $directoriesToCreate = @(
        $tempRoot,
        $newContext.paths.extractedPath,
        $newContext.paths.decompiledRoot,
        $outputRoot
    )
    
    foreach ($dir in $directoriesToCreate) {
        if (-not [string]::IsNullOrEmpty($dir)) {
            if (-not (Test-Path $dir)) {
                try {
                    New-Item -Path $dir -ItemType Directory -Force | Out-Null
                    Log-Debug $logger "Created directory: $dir"
                    $result.DirectoriesCreated += $dir
                } catch {
                    Log-Error $logger "Failed to create directory: $dir - $($_.Exception.Message)"
                    $result.Errors += "Failed to create directory: $dir"
                    $result.Success = $false
                }
            }
        }
    }
    
    # -------------------------------------------------------------------------
    # 6. Save Initial Context
    # -------------------------------------------------------------------------
    $contextPath = Join-Path $tempRoot "context.json"
    
    try {
        $json = $newContext | ConvertTo-Json -Depth 10
        Write-FileUTF8NoBOM -FilePath $contextPath -Content $json
        Log-Info $logger "Context saved to: $contextPath"
    } catch {
        Log-Warning $logger "Failed to save context: $($_.Exception.Message)"
    }
    
    # -------------------------------------------------------------------------
    # Summary
    # -------------------------------------------------------------------------
    Log-Info $logger "----------------------------------------------"
    Log-Info $logger "Validation Summary:"
    Log-Info $logger "  Source JAR:    $jarSizeMB MB"
    Log-Info $logger "  Java:          $($result.JavaVersion)"
    Log-Info $logger "  Gradle:        $(if ($result.GradleAvailable) { $result.GradleVersion } else { 'Not found (optional)' })"
    Log-Info $logger "  Temp Dir:      $tempRoot"
    Log-Info $logger "  Output Dir:    $outputRoot"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step0" $result.Success
    
    return @{
        Success = $result.Success
        Context = $newContext
        Result = $result
    }
}
