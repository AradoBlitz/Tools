# ==============================================================================
# Step2_Classification.ps1 - Library Classification
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Classifies libraries as internal or binary-library.

.DESCRIPTION
    This step performs:
    - Base package determination
    - Library classification based on packages
    - Root package extraction for internal libraries
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step2Classification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    
    $logger = New-LoggerContext -Context "Step2"
    
    Log-StepStart $logger "Step2: Classification" "Classifying libraries as internal or binary"
    
    $result = @{
        Success = $true
        InternalLibraries = 0
        BinaryLibraries = 0
        SkippedLibraries = 0
        Errors = @()
        Warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 1. Validate Base Package
    # -------------------------------------------------------------------------
    Log-Info $logger "Validating base package..."
    
    $basePackage = $Context.project.basePackage
    
    if (-not $basePackage) {
        Log-Error $logger "Base package not determined. Cannot classify libraries."
        $result.Success = $false
        $result.Errors += "Base package not determined"
        return $result
    }
    
    # Get root package (first 2 parts)
    $rootPackage = ($basePackage.Split('.') | Select-Object -First 2) -join "."
    $rootPattern = "^" + $rootPackage.Replace('.', '\.')
    
    Log-Info $logger "Base package: $basePackage"
    Log-Info $logger "Root pattern: $rootPattern"
    
    # -------------------------------------------------------------------------
    # 2. Blacklist - libraries that are always binary
    # -------------------------------------------------------------------------
    $blacklist = @("transport", "aspectj", "crypto", "security", "hikari", "spring", "hibernate", "jackson", "slf4j", "log4j", "commons", "apache")
    
    # -------------------------------------------------------------------------
    # 3. Classify Libraries (FAST - packages already extracted in Step1)
    # -------------------------------------------------------------------------
    Log-Info $logger "Classifying libraries..."
    
    # WRAPPED IN @() for PS 5.1 compatibility
    $libraries = @($Context.libraries)
    $modules = @()
    
    foreach ($library in $libraries) {
        $status = "binary-library"
        $isBlacklisted = $false
        
        # Check blacklist first
        foreach ($black in $blacklist) {
            if ($library.fileName -match $black) {
                $isBlacklisted = $true
                break
            }
        }
        
        # If not blacklisted, check packages
        if (-not $isBlacklisted) {
            # WRAPPED IN @() for PS 5.1 compatibility
            $libPackages = @($library.packages)
            
            foreach ($pkg in $libPackages) {
                if ($pkg -match $rootPattern) {
                    $status = "internal"
                    break
                }
            }
        }
        
        $library.status = $status
        
        if ($status -eq "internal") {
            # Generate module name from artifact ID or filename
            if ($library.artifactId) {
                $library.moduleName = $library.artifactId
            } else {
                # Generate from filename
                $moduleName = $library.fileName -replace '\.jar$', ''
                $moduleName = $moduleName -replace '-\d+(\.\d+)*.*$', ''
                $library.moduleName = $moduleName
            }
            
            $result.InternalLibraries++
            
            # Create module entry
            $module = @{
                name = $library.moduleName
                path = $library.moduleName
                packages = $library.packages
                dependencies = @()
            }
            $modules += $module
            
            Log-Debug $logger "INTERNAL: $($library.fileName) -> $($library.moduleName)"
        } else {
            $library.moduleName = $null
            $result.BinaryLibraries++
            Log-Debug $logger "BINARY: $($library.fileName)"
        }
    }
    
    # -------------------------------------------------------------------------
    # 4. Add app-main module for main classes
    # -------------------------------------------------------------------------
    $mainModule = @{
        name = "app-main"
        path = "app-main"
        packages = @("$basePackage")
        dependencies = @()
    }
    $modules += $mainModule
    
    $Context.modules = $modules
    
    # -------------------------------------------------------------------------
    # 5. Update Context
    # -------------------------------------------------------------------------
    $Context.libraries = $libraries
    $Context.meta.currentStep = 2
    $Context.meta.status = "Classification"
    
    # -------------------------------------------------------------------------
    # 6. Save Context
    # -------------------------------------------------------------------------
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
    Log-Info $logger "Classification Summary:"
    Log-Info $logger "  Base Package:      $basePackage"
    Log-Info $logger "  Root Pattern:      $rootPattern"
    Log-Info $logger "  Internal Libraries: $($result.InternalLibraries)"
    Log-Info $logger "  Binary Libraries:   $($result.BinaryLibraries)"
    Log-Info $logger "  Modules Created:    $(@($modules).Count)"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step2" $result.Success
    
    return $result
}
