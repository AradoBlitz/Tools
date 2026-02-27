# ==============================================================================
# Step3_Decompilation.ps1 - Decompilation of Internal Libraries
# Version: 2.4
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Decompiles internal libraries using Vineflower decompiler.

.DESCRIPTION
    This step performs:
    - Decompilation of BOOT-INF/classes
    - Decompilation of internal library JARs
    - Package structure preservation
    
    Vineflower parameters (from TZ):
    -Xmx4g -dgs=1 -rsy=1 -rbr=1 -lit=1 -ner=1 -nls=1 -ind="    "
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step3Decompilation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context,
        
        [Parameter(Mandatory = $false)]
        [string]$DecompilerPath = ""
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    
    $logger = New-LoggerContext -Context "Step3"
    
    Log-StepStart $logger "Step3: Decompilation" "Decompiling internal libraries"
    
    $result = @{
        Success = $true
        TotalFilesDecompiled = 0
        MainClassesDecompiled = 0
        LibrariesDecompiled = 0
        Errors = @()
        Warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 1. Find Decompiler (Vineflower only as per TZ)
    # -------------------------------------------------------------------------
    Log-Info $logger "Locating Vineflower decompiler..."
    
    if (-not $DecompilerPath) {
        # Try common locations
        $scriptRoot = Split-Path -Parent $scriptDir
        $possiblePaths = @(
            (Join-Path $scriptRoot "bin\vineflower.jar"),
            (Join-Path $scriptRoot "vineflower.jar"),
            (Join-Path $env:USERPROFILE "Tools\vineflower.jar")
        )
        
        foreach ($path in $possiblePaths) {
            if (Test-Path $path) {
                $DecompilerPath = $path
                break
            }
        }
        
        # Try Gradle cache with wildcard (separate handling)
        if (-not $DecompilerPath) {
            $gradleCacheBase = Join-Path $env:USERPROFILE ".gradle\caches\modules-2\files-2.1\org.vineflower"
            if (Test-Path $gradleCacheBase) {
                $found = @(Get-ChildItem -Path $gradleCacheBase -Recurse -Filter "vineflower*.jar" -ErrorAction SilentlyContinue | Select-Object -First 1)
                if (@($found).Count -gt 0) {
                    $DecompilerPath = $found[0].FullName
                }
            }
        }
    }
    
    if (-not $DecompilerPath -or -not (Test-Path $DecompilerPath)) {
        # Download Vineflower
        Log-Warning $logger "Vineflower not found. Attempting to download..."
        
        $binDir = Join-Path (Split-Path -Parent $scriptDir) "bin"
        if (-not (Test-Path $binDir)) {
            New-Item -Path $binDir -ItemType Directory -Force | Out-Null
        }
        
        # Vineflower release URL (latest: 1.11.2)
        $vineflowerUrl = "https://github.com/Vineflower/vineflower/releases/download/1.11.2/vineflower-1.11.2.jar"
        $DecompilerPath = Join-Path $binDir "vineflower.jar"
        
        try {
            Log-Info $logger "Downloading Vineflower from: $vineflowerUrl"
            $webClient = New-Object System.Net.WebClient
            $webClient.DownloadFile($vineflowerUrl, $DecompilerPath)
            Log-Info $logger "Vineflower downloaded to: $DecompilerPath"
        } catch {
            Log-Error $logger "Failed to download Vineflower: $($_.Exception.Message)"
            Log-Error $logger "Please download manually from: https://github.com/Vineflower/vineflower/releases"
            $result.Success = $false
            $result.Errors += "Vineflower not found and download failed"
            return $result
        }
    }
    
    Log-Info $logger "Using decompiler: $DecompilerPath"
    
    # -------------------------------------------------------------------------
    # 2. Create Output Directory
    # -------------------------------------------------------------------------
    $decompiledRoot = $Context.paths.decompiledRoot
    
    if (Test-Path $decompiledRoot) {
        Remove-Item -Path $decompiledRoot -Recurse -Force
    }
    New-Item -Path $decompiledRoot -ItemType Directory -Force | Out-Null
    
    # -------------------------------------------------------------------------
    # 3. Decompile Main Classes (BOOT-INF/classes)
    # -------------------------------------------------------------------------
    Log-Info $logger "Decompiling main classes..."
    
    $mainClassesPath = Join-Path $Context.paths.extractedPath "BOOT-INF\classes"
    $mainClassesOutput = Join-Path $decompiledRoot "app-main"
    
    if (Test-Path $mainClassesPath) {
        New-Item -Path $mainClassesOutput -ItemType Directory -Force | Out-Null
        
        $decompileResult = Invoke-Decompiler -DecompilerPath $DecompilerPath -InputPath $mainClassesPath -OutputPath $mainClassesOutput -Logger $logger
        
        if ($decompileResult.Success) {
            $result.MainClassesDecompiled = $decompileResult.FilesDecompiled
            $result.TotalFilesDecompiled += $decompileResult.FilesDecompiled
            Log-Info $logger "Main classes decompiled: $($decompileResult.FilesDecompiled) files"
        } else {
            Log-Warning $logger "Main classes decompilation had issues: $($decompileResult.Error)"
            $result.Warnings += "Main classes decompilation issues"
        }
    } else {
        Log-Warning $logger "BOOT-INF/classes not found, skipping main classes decompilation"
    }
    
    # -------------------------------------------------------------------------
    # 4. Decompile Internal Libraries
    # -------------------------------------------------------------------------
    Log-Info $logger "Decompiling internal libraries..."
    
    # WRAPPED IN @() for PS 5.1 compatibility
    $internalLibs = @($Context.libraries | Where-Object { $_.status -eq "internal" })
    
    Log-Info $logger "Found $(@($internalLibs).Count) internal libraries to decompile"
    
    foreach ($lib in $internalLibs) {
        $libPath = $lib.basePath
        $moduleName = $lib.moduleName
        $outputPath = Join-Path $decompiledRoot $moduleName
        
        if (-not (Test-Path $libPath)) {
            Log-Warning $logger "Library not found: $libPath"
            continue
        }
        
        New-Item -Path $outputPath -ItemType Directory -Force | Out-Null
        
        Log-Info $logger "Decompiling: $moduleName ($($lib.fileName))"
        
        $decompileResult = Invoke-Decompiler -DecompilerPath $DecompilerPath -InputPath $libPath -OutputPath $outputPath -Logger $logger
        
        if ($decompileResult.Success) {
            $lib.decompiledFiles = $decompileResult.FilesDecompiled
            $lib.decompiledPath = $outputPath
            $result.TotalFilesDecompiled += $decompileResult.FilesDecompiled
            $result.LibrariesDecompiled++
            Log-Debug $logger "  -> $($decompileResult.FilesDecompiled) files"
        } else {
            Log-Warning $logger "  -> Failed: $($decompileResult.Error)"
            $result.Warnings += "Decompilation failed for $($lib.fileName)"
        }
    }
    
    # -------------------------------------------------------------------------
    # 5. Validate Results
    # -------------------------------------------------------------------------
    Log-Info $logger "Validating decompilation results..."
    
    if ($result.TotalFilesDecompiled -eq 0) {
        Log-Error $logger "CRITICAL: No files were decompiled!"
        $result.Success = $false
        $result.Errors += "No files decompiled - check decompiler and input files"
    } else {
        Log-Info $logger "Total files decompiled: $($result.TotalFilesDecompiled)"
    }
    
    # -------------------------------------------------------------------------
    # 6. Update Context
    # -------------------------------------------------------------------------
    $Context.paths.decompiledRoot = $decompiledRoot
    $Context.meta.currentStep = 3
    $Context.meta.status = "Decompilation"
    
    # Save Context
    $contextPath = Join-Path $Context.paths.tempRoot "context.json"
    
    try {
        $json = $Context | ConvertTo-Json -Depth 10
        Write-FileUTF8NoBOM -FilePath $contextPath -Content $json
        Log-Debug $logger "Context updated: $contextPath"
    } catch {
        Log-Warning $logger "Failed to save context: $($_.Exception.Message)"
    }
    
    # -------------------------------------------------------------------------
    # Summary
    # -------------------------------------------------------------------------
    Log-Info $logger "----------------------------------------------"
    Log-Info $logger "Decompilation Summary:"
    Log-Info $logger "  Main Classes:      $($result.MainClassesDecompiled) files"
    Log-Info $logger "  Libraries:         $($result.LibrariesDecompiled)"
    Log-Info $logger "  Total Files:       $($result.TotalFilesDecompiled)"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step3" $result.Success
    
    return $result
}

# ==============================================================================
# HELPER FUNCTIONS
# ==============================================================================

function Invoke-Decompiler {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DecompilerPath,
        
        [Parameter(Mandatory = $true)]
        [string]$InputPath,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        
        [Parameter(Mandatory = $false)]
        $Logger = $null
    )
    
    $result = @{
        Success = $false
        FilesDecompiled = 0
        Error = ""
    }
    
    # Vineflower parameters from TZ:
    # -Xmx4g -dgs=1 -rsy=1 -rbr=1 -lit=1 -ner=1 -nls=1 -ind="    "
    $jvmArgs = "-Xmx4g"
    $vineflowerArgs = "-dgs=1 -rsy=1 -rbr=1 -lit=1 -ner=1 -nls=1 -ind=`"    `""
    
    # Vineflower/Fernflower syntax: [options] <input> <output>
    # Input can be: JAR file, directory, or class file
    # Output must be existing directory with trailing slash
    if (-not (Test-Path $OutputPath)) {
        New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
    }
    $arguments = "$vineflowerArgs `"$InputPath`" `"$OutputPath`""
    
    # Log command for debugging
    if ($Logger) {
        Log-Debug $Logger "Decompiler command: java $jvmArgs -jar `"$DecompilerPath`" $arguments"
    }
    
    # Setup process
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "java"
    $psi.Arguments = "$jvmArgs -jar `"$DecompilerPath`" $arguments"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    
    $outputBuilder = New-Object System.Text.StringBuilder
    $errorBuilder = New-Object System.Text.StringBuilder
    
    $outputAction = {
        param([object]$sender, [System.Diagnostics.DataReceivedEventArgs]$e)
        if (-not [string]::IsNullOrEmpty($e.Data)) {
            $outputBuilder.AppendLine($e.Data) | Out-Null
        }
    }
    
    $errorAction = {
        param([object]$sender, [System.Diagnostics.DataReceivedEventArgs]$e)
        if (-not [string]::IsNullOrEmpty($e.Data)) {
            $errorBuilder.AppendLine($e.Data) | Out-Null
        }
    }
    
    $outputEvent = Register-ObjectEvent -InputObject $process -EventName OutputDataReceived -Action $outputAction
    $errorEvent = Register-ObjectEvent -InputObject $process -EventName ErrorDataReceived -Action $errorAction
    
    try {
        $process.Start() | Out-Null
        $process.BeginOutputReadLine()
        $process.BeginErrorReadLine()
        
        # Wait with timeout (10 minutes for large files)
        $timedOut = $false
        if (-not $process.WaitForExit(600000)) {
            $timedOut = $true
            try { $process.Kill() } catch { }
        }
        
        $process.WaitForExit()
        
        $output = $outputBuilder.ToString()
        $errors = $errorBuilder.ToString()
        $exitCode = $process.ExitCode
        
        Unregister-Event -SourceIdentifier $outputEvent.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errorEvent.Name -ErrorAction SilentlyContinue
        
        # Count decompiled files
        if (Test-Path $OutputPath) {
            # WRAPPED IN @() for PS 5.1 compatibility
            $javaFiles = @(Get-ChildItem -Path $OutputPath -Filter "*.java" -Recurse)
            $result.FilesDecompiled = @($javaFiles).Count
        }
        
        $result.Success = ($result.FilesDecompiled -gt 0 -and -not $timedOut)
        
        if ($timedOut) {
            $result.Error = "Timeout"
        } elseif ($exitCode -ne 0 -and $result.FilesDecompiled -eq 0) {
            $result.Error = $errors
        }
        
    } catch {
        Unregister-Event -SourceIdentifier $outputEvent.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errorEvent.Name -ErrorAction SilentlyContinue
        $result.Error = $_.Exception.Message
    }
    
    return $result
}
