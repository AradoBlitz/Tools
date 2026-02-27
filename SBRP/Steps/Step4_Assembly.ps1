# ==============================================================================
# Step4_Assembly.ps1 - Multi-Module Project Assembly
# Version: 2.4
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Assembles multi-module Gradle project structure.

.DESCRIPTION
    This step performs:
    - Creation of multi-module Gradle structure
    - Copying decompiled sources to modules
    - Generation of build.gradle, settings.gradle
    - Resource file relocation
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step4Assembly {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Gradle.ps1")
    
    $logger = New-LoggerContext -Context "Step4"
    
    Log-StepStart $logger "Step4: Assembly" "Assembling multi-module Gradle project"
    
    $result = @{
        Success = $true
        ModulesCreated = 0
        FilesCopied = 0
        ResourcesMoved = 0
        Errors = @()
        Warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 1. Create Output Directory Structure
    # -------------------------------------------------------------------------
    Log-Info $logger "Creating output directory structure..."
    
    $outputRoot = $Context.paths.outputRoot
    $decompiledRoot = $Context.paths.decompiledRoot
    
    if (Test-Path $outputRoot) {
        Remove-Item -Path $outputRoot -Recurse -Force
    }
    New-Item -Path $outputRoot -ItemType Directory -Force | Out-Null
    
    # -------------------------------------------------------------------------
    # 2. Collect All Modules
    # -------------------------------------------------------------------------
    Log-Info $logger "Collecting module information..."
    
    # WRAPPED IN @() for PS 5.1 compatibility
    $modules = @()
    $moduleNames = @()
    
    # Add internal library modules
    $internalLibs = @($Context.libraries | Where-Object { $_.status -eq "internal" })
    
    foreach ($lib in $internalLibs) {
        $decompiledPath = Join-Path $decompiledRoot $lib.moduleName
        
        if (Test-Path $decompiledPath) {
            $module = @{
                name = $lib.moduleName
                path = $lib.moduleName
                sourcePath = $decompiledPath
                packages = $lib.packages
                dependencies = @()
                isMain = $false
            }
            $modules += $module
            $moduleNames += $lib.moduleName
        }
    }
    
    # Add app-main module
    $mainClassesPath = Join-Path $decompiledRoot "app-main"
    $detectedMainClass = $Context.project.mainClass
    
    if (Test-Path $mainClassesPath) {
        # Find packages in main classes
        $mainPackages = @{}
        $mainJavaFiles = @(Get-ChildItem -Path $mainClassesPath -Filter "*.java" -Recurse)
        
        # ALWAYS try to find @SpringBootApplication as fallback/verification
        Log-Info $logger "Searching for @SpringBootApplication annotation..."
        
        foreach ($file in $mainJavaFiles) {
            $content = Read-FileUTF8 -FilePath $file.FullName
            if ($content -match '@SpringBootApplication') {
                # Extract package and class name
                $pkg = ""
                $cls = ""
                if ($content -match 'package\s+([\w.]+)\s*;') {
                    $pkg = $matches[1]
                }
                if ($content -match 'public\s+class\s+(\w+)') {
                    $cls = $matches[1]
                }
                if ($pkg -and $cls) {
                    $springBootMainClass = "$pkg.$cls"
                    Log-Info $logger "Found @SpringBootApplication: $springBootMainClass"
                    
                    # Use @SpringBootApplication class (overrides manifest if different)
                    if ($detectedMainClass -ne $springBootMainClass) {
                        Log-Info $logger "Using @SpringBootApplication class instead of manifest mainClass"
                        $detectedMainClass = $springBootMainClass
                    }
                    break
                }
            }
        }
        
        if (-not $detectedMainClass) {
            Log-Warning $logger "No main class found - bootRun may not work"
        }
        
        foreach ($file in $mainJavaFiles) {
            $content = Read-FileUTF8 -FilePath $file.FullName
            if ($content -match 'package\s+([\w.]+)\s*;') {
                $mainPackages[$matches[1]] = $true
            }
        }
        
        $appMainModule = @{
            name = "app-main"
            path = "app-main"
            sourcePath = $mainClassesPath
            packages = @($mainPackages.Keys)
            dependencies = @()
            isMain = $true
            mainClass = $detectedMainClass
        }
        $modules += $appMainModule
        $moduleNames += "app-main"
        
        Log-Info $logger "app-main module: mainClass = $detectedMainClass"
    }
    
    Log-Info $logger "Modules to create: $(@($modules).Count)"
    
    # -------------------------------------------------------------------------
    # 3. Generate Root Gradle Files
    # -------------------------------------------------------------------------
    Log-Info $logger "Generating root Gradle files..."
    Log-Info $logger "Using Spring Boot version: $($Context.build.springBootVersion)"
    Log-Info $logger "Using Java version: $($Context.project.javaVersion)"
    
    # Generate settings.gradle
    $moduleIncludes = ($moduleNames | ForEach-Object { "include '$_'" }) -join "`n"
    $settingsContent = New-SettingsGradle -ProjectName $Context.project.name -Modules $moduleNames
    $settingsPath = Join-Path $outputRoot "settings.gradle"
    Write-FileUTF8NoBOM -FilePath $settingsPath -Content $settingsContent
    
    # Generate root build.gradle
    $rootBuildContent = New-RootBuildGradle -ProjectGroup $Context.project.basePackage -ProjectVersion $Context.project.version -JavaVersion $Context.project.javaVersion -SpringBootVersion $Context.build.springBootVersion -DependencyManagementVersion $Context.build.dependencyManagementVersion
    $rootBuildPath = Join-Path $outputRoot "build.gradle"
    Write-FileUTF8NoBOM -FilePath $rootBuildPath -Content $rootBuildContent
    
    # Generate gradle.properties
    $gradlePropsContent = New-GradleProperties
    $gradlePropsPath = Join-Path $outputRoot "gradle.properties"
    Write-FileUTF8NoBOM -FilePath $gradlePropsPath -Content $gradlePropsContent
    
    # Generate Gradle wrapper
    New-GradleWrapper -ProjectPath $outputRoot | Out-Null
    
    # -------------------------------------------------------------------------
    # 4. Create Module Directories and Copy Sources
    # -------------------------------------------------------------------------
    Log-Info $logger "Creating module directories..."
    
    foreach ($module in $modules) {
        $modulePath = Join-Path $outputRoot $module.path
        $srcMainJava = Join-Path $modulePath "src\main\java"
        $srcMainResources = Join-Path $modulePath "src\main\resources"
        
        # Create directories
        New-Item -Path $srcMainJava -ItemType Directory -Force | Out-Null
        New-Item -Path $srcMainResources -ItemType Directory -Force | Out-Null
        
        # Copy Java files
        if (Test-Path $module.sourcePath) {
            $javaFiles = @(Get-ChildItem -Path $module.sourcePath -Recurse)
            
            foreach ($item in $javaFiles) {
                if ($item.PSIsContainer) {
                    continue
                }
                
                $relativePath = $item.FullName.Substring($module.sourcePath.Length + 1)
                $destPath = Join-Path $srcMainJava $relativePath
                $destDir = Split-Path -Parent $destPath
                
                # Check if it's a Java file or resource
                $isJava = $item.Extension -eq ".java"
                
                # Resource file extensions (add more as needed)
                $resourceExtensions = @(
                    # Config files
                    ".xml", ".properties", ".yml", ".yaml", ".json", ".txt",
                    ".ini", ".conf", ".cfg", ".config",
                    # Templates
                    ".html", ".htm", ".css", ".js", ".ftl", ".vm", ".tpl",
                    # Data files
                    ".csv", ".sql", ".xsd", ".dtd", ".tld",
                    # Other common resources
                    ".ico", ".png", ".jpg", ".jpeg", ".gif", ".svg",
                    ".woff", ".woff2", ".ttf", ".eot"
                )
                $isResource = $resourceExtensions -contains $item.Extension.ToLower()
                
                if ($isJava) {
                    # Copy Java file
                    if (-not (Test-Path $destDir)) {
                        New-Item -Path $destDir -ItemType Directory -Force | Out-Null
                    }
                    Copy-Item -Path $item.FullName -Destination $destPath -Force
                    $result.FilesCopied++
                } elseif ($isResource) {
                    # Move to resources
                    $resourcePath = Join-Path $srcMainResources $relativePath
                    $resourceDir = Split-Path -Parent $resourcePath
                    if (-not (Test-Path $resourceDir)) {
                        New-Item -Path $resourceDir -ItemType Directory -Force | Out-Null
                    }
                    Copy-Item -Path $item.FullName -Destination $resourcePath -Force
                    $result.ResourcesMoved++
                }
            }
        }
        
        # Generate module build.gradle
        $moduleMainClass = if ($module.isMain) { $module.mainClass } else { "" }
        $moduleBuildContent = New-ModuleBuildGradle -ModuleDependencies $module.dependencies -ExternalDependencies @() -IsMainModule $module.isMain -SpringBootVersion $Context.build.springBootVersion -MainClass $moduleMainClass
        $moduleBuildPath = Join-Path $modulePath "build.gradle"
        Write-FileUTF8NoBOM -FilePath $moduleBuildPath -Content $moduleBuildContent
        
        $result.ModulesCreated++
        Log-Debug $logger "Created module: $($module.name)"
    }
    
    # -------------------------------------------------------------------------
    # 5. Copy Binary Library JARs to libs/
    # -------------------------------------------------------------------------
    Log-Info $logger "Copying binary library JARs to libs/..."
    
    $libsDir = Join-Path $outputRoot "libs"
    New-Item -Path $libsDir -ItemType Directory -Force | Out-Null
    
    $binaryLibs = @($Context.libraries | Where-Object { $_.status -eq "binary-library" })
    $binaryLibsCopied = 0
    
    foreach ($lib in $binaryLibs) {
        $sourcePath = $lib.basePath
        if (Test-Path $sourcePath) {
            $destPath = Join-Path $libsDir $lib.fileName
            Copy-Item -Path $sourcePath -Destination $destPath -Force
            $binaryLibsCopied++
        }
    }
    
    Log-Info $logger "Copied $binaryLibsCopied binary library JARs to libs/"
    
    # -------------------------------------------------------------------------
    # 6. Copy Application Resources
    # -------------------------------------------------------------------------
    Log-Info $logger "Copying application resources..."
    
    $extractedPath = $Context.paths.extractedPath
    $resourcesSourcePath = Join-Path $extractedPath "BOOT-INF\classes"
    
    if (Test-Path $resourcesSourcePath) {
        $appMainResources = Join-Path $outputRoot "app-main\src\main\resources"
        
        # Copy non-class files from BOOT-INF/classes
        $resourceFiles = @(Get-ChildItem -Path $resourcesSourcePath -Recurse)
        
        foreach ($item in $resourceFiles) {
            if ($item.PSIsContainer) {
                continue
            }
            
            $relativePath = $item.FullName.Substring($resourcesSourcePath.Length + 1)
            
            # Skip .class files
            if ($item.Extension -eq ".class") {
                continue
            }
            
            $destPath = Join-Path $appMainResources $relativePath
            $destDir = Split-Path -Parent $destPath
            
            if (-not (Test-Path $destDir)) {
                New-Item -Path $destDir -ItemType Directory -Force | Out-Null
            }
            
            Copy-Item -Path $item.FullName -Destination $destPath -Force
            $result.ResourcesMoved++
        }
    }
    
    # -------------------------------------------------------------------------
    # 7. Update Context with Modules
    # -------------------------------------------------------------------------
    $Context.modules = $modules
    $Context.meta.currentStep = 4
    $Context.meta.status = "Assembly"
    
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
    Log-Info $logger "Assembly Summary:"
    Log-Info $logger "  Modules Created:   $($result.ModulesCreated)"
    Log-Info $logger "  Files Copied:      $($result.FilesCopied)"
    Log-Info $logger "  Resources Moved:   $($result.ResourcesMoved)"
    Log-Info $logger "  Binary Libs:       $binaryLibsCopied"
    Log-Info $logger "  Output Path:       $outputRoot"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step4" $result.Success
    
    return $result
}
