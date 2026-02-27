# ==============================================================================
# Step1_Discovery.ps1 - JAR Discovery and Extraction
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Discovers and extracts JAR file structure.

.DESCRIPTION
    This step performs:
    - JAR extraction (handles Spring Boot executable JAR)
    - MANIFEST.MF parsing
    - Library indexing from BOOT-INF/lib
    - SHA1 hash calculation
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step1Discovery {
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
    
    $logger = New-LoggerContext -Context "Step1"
    
    Log-StepStart $logger "Step1: Discovery" "Extracting and analyzing JAR structure"
    
    $result = @{
        Success = $true
        IsSpringBootApplication = $false
        LibrariesFound = 0
        MainClassesFound = 0
        Errors = @()
        Warnings = @()
    }
    
    # -------------------------------------------------------------------------
    # 1. Extract JAR
    # -------------------------------------------------------------------------
    Log-Info $logger "Extracting JAR file..."
    
    $jarPath = $Context.paths.sourceJar
    $extractPath = $Context.paths.extractedPath
    
    try {
        $extractResult = Expand-JarFile -JarPath $jarPath -OutputPath $extractPath -Logger $logger
        
        if ($extractResult.Success) {
            Log-Info $logger "JAR extracted successfully"
            if ($extractResult.IsSpringBootExecutable) {
                Log-Info $logger "Spring Boot executable JAR detected (ZIP at offset $($extractResult.ZipOffset))"
                $result.IsSpringBootApplication = $true
            }
        } else {
            throw "Extraction failed"
        }
    } catch {
        Log-Error $logger "Failed to extract JAR: $($_.Exception.Message)"
        $result.Success = $false
        $result.Errors += "Failed to extract JAR: $($_.Exception.Message)"
        return $result
    }
    
    # -------------------------------------------------------------------------
    # 2. Parse MANIFEST.MF
    # -------------------------------------------------------------------------
    Log-Info $logger "Parsing MANIFEST.MF..."
    
    $manifest = Get-JarManifest -ExtractedPath $extractPath
    
    if ($manifest.Count -gt 0) {
        Log-Info $logger "MANIFEST.MF entries: $($manifest.Count)"
        
        # Extract main class
        if ($manifest.ContainsKey("Main-Class")) {
            $Context.project.mainClass = $manifest["Main-Class"]
            Log-Info $logger "Main-Class: $($Context.project.mainClass)"
        }
        
        # Extract Spring Boot version
        if ($manifest.ContainsKey("Spring-Boot-Version")) {
            $bootVersion = $manifest["Spring-Boot-Version"]
            $Context.project.bootVersion = $bootVersion
            $Context.build.springBootVersion = $bootVersion
            Log-Info $logger "Spring-Boot-Version: $bootVersion"
            
            # Determine Java and Gradle versions based on Spring Boot version
            $requirements = Get-SpringBootRequirements -BootVersion $bootVersion
            
            if ($requirements.Gradle) {
                $Context.build.gradleVersion = $requirements.Gradle
                Log-Info $logger "Gradle version (from Spring Boot $bootVersion): $($requirements.Gradle)"
            }
            
            if ($requirements.MaxJava) {
                $Context.build.maxJavaVersion = $requirements.MaxJava
                Log-Info $logger "Max Java version (from Spring Boot $bootVersion): $($requirements.MaxJava)"
            }
            
            if ($requirements.MinJava) {
                $Context.build.minJavaVersion = $requirements.MinJava
                Log-Info $logger "Min Java version (from Spring Boot $bootVersion): $($requirements.MinJava)"
            }
        }
        
        # Extract Build-Jdk for Java version detection
        if ($manifest.ContainsKey("Build-Jdk")) {
            $buildJdk = $manifest["Build-Jdk"]
            Log-Info $logger "Build-Jdk: $buildJdk"
            
            # Parse Java version from Build-Jdk
            # Examples: "1.8.0_211", "11.0.1", "17.0.1", "25"
            $javaVersion = $null
            
            if ($buildJdk -match '^1\.(\d+)') {
                # Java 8 and below: 1.8.0_211 -> 1.8
                $javaVersion = "1.$($matches[1])"
            } elseif ($buildJdk -match '^(\d+)') {
                $majorVersion = [int]$matches[1]
                if ($majorVersion -ge 9) {
                    $javaVersion = [string]$majorVersion
                } else {
                    $javaVersion = "1.8"
                }
            }
            
            if ($javaVersion) {
                # Apply CAP based on Spring Boot compatibility table
                $maxJava = $Context.build.maxJavaVersion
                if ($maxJava) {
                    $javaMajor = $javaVersion
                    if ($javaVersion -match '^1\.(\d+)') {
                        $javaMajor = $matches[1]
                    }
                    $maxJavaMajor = $maxJava
                    if ($maxJava -match '^1\.(\d+)') {
                        $maxJavaMajor = $matches[1]
                    }
                    
                    if ([int]$javaMajor -gt [int]$maxJavaMajor) {
                        Log-Warning $logger "Build-Jdk $buildJdk exceeds MaxJava $maxJava for Spring Boot - using $maxJava"
                        $javaVersion = $maxJava
                    }
                }
                
                $Context.project.javaVersion = $javaVersion
                Log-Info $logger "Java version (from Build-Jdk): $javaVersion"
            }
        }
        
        # If Java version not determined from Build-Jdk, use MaxJava from Spring Boot
        if (-not $Context.project.javaVersion -and $Context.build.maxJavaVersion) {
            $Context.project.javaVersion = $Context.build.maxJavaVersion
            Log-Info $logger "Java version (from Spring Boot MaxJava): $($Context.build.maxJavaVersion)"
        }
        
        # Fallback: Java 1.8
        if (-not $Context.project.javaVersion) {
            $Context.project.javaVersion = "1.8"
            Log-Warning $logger "Java version not detected - using default 1.8"
        }
        
        # Extract Start-Class (actual main class in Spring Boot)
        if ($manifest.ContainsKey("Start-Class")) {
            $Context.project.mainClass = $manifest["Start-Class"]
            Log-Info $logger "Start-Class: $($Context.project.mainClass)"
        }
    } else {
        Log-Warning $logger "MANIFEST.MF not found or empty"
    }
    
    # -------------------------------------------------------------------------
    # 3. Determine Base Package
    # -------------------------------------------------------------------------
    Log-Info $logger "Determining base package..."
    
    if ($Context.project.mainClass) {
        # Extract base package from main class
        $mainClassParts = $Context.project.mainClass -split '\.'
        if ($mainClassParts.Count -ge 2) {
            # Take first 2-3 parts as base package
            $basePackageParts = $mainClassParts[0..[Math]::Min(2, $mainClassParts.Count - 2)]
            $Context.project.basePackage = $basePackageParts -join '.'
            Log-Info $logger "Base package (from main class): $($Context.project.basePackage)"
        }
    }
    
    # -------------------------------------------------------------------------
    # 4. Index Libraries (with FAST package extraction)
    # -------------------------------------------------------------------------
    Log-Info $logger "Indexing libraries..."
    
    # Load ZIP assembly for fast reading
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    
    $libPath = Join-Path $extractPath "BOOT-INF\lib"
    $libraries = @()
    
    if (Test-Path $libPath) {
        # WRAPPED IN @() for PS 5.1 compatibility
        $jarFiles = @(Get-ChildItem -Path $libPath -Filter "*.jar")
        
        Log-Info $logger "Found $(@($jarFiles).Count) JAR files in BOOT-INF/lib"
        Log-Info $logger "Extracting packages from libraries (fast mode)..."
        
        $processedCount = 0
        $totalCount = @($jarFiles).Count
        
        foreach ($jarFile in $jarFiles) {
            $processedCount++
            
            # Progress every 100 files
            if ($processedCount % 100 -eq 0) {
                Log-Info $logger "  Progress: $processedCount / $totalCount"
            }
            
            $sha1 = Get-FileSHA1 -FilePath $jarFile.FullName
            
            # Try to extract Maven coordinates from filename
            $mavenCoords = $null
            $artifactId = $null
            $version = $null
            
            # Pattern: artifactid-version.jar or artifactid-version-classifier.jar
            if ($jarFile.BaseName -match '^([a-zA-Z0-9_-]+)-(\d+(?:\.\d+)*(?:[.-][a-zA-Z0-9]+)?)$') {
                $artifactId = $matches[1]
                $version = $matches[2]
            }
            
            # FAST: Extract packages using ZipFile.OpenRead (no extraction!)
            $packages = @{}
            $zipArchive = $null
            
            try {
                $zipArchive = [System.IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
                
                foreach ($entry in $zipArchive.Entries) {
                    # Only .class files
                    if ($entry.FullName -like "*.class") {
                        $dirPath = Split-Path -Parent $entry.FullName
                        if ($dirPath) {
                            $packageName = $dirPath.Replace('\', '.').Replace('/', '.')
                            $packages[$packageName] = $true
                        }
                    }
                }
            } catch {
                # Ignore errors - some JARs might be malformed
            } finally {
                if ($zipArchive) {
                    $zipArchive.Dispose()
                }
            }
            
            $library = @{
                fileName = $jarFile.Name
                basePath = $jarFile.FullName
                sha1 = $sha1
                status = "unknown"
                packages = @($packages.Keys)
                moduleName = $null
                mavenCoords = $mavenCoords
                artifactId = $artifactId
                version = $version
                sizeBytes = $jarFile.Length
            }
            
            $libraries += $library
        }
        
        $result.LibrariesFound = @($libraries).Count
        Log-Info $logger "Packages extracted for all libraries"
    } else {
        Log-Warning $logger "BOOT-INF/lib not found - may not be a Spring Boot application"
        $result.Warnings += "BOOT-INF/lib not found"
    }
    
    # -------------------------------------------------------------------------
    # 5. Index Main Classes
    # -------------------------------------------------------------------------
    Log-Info $logger "Indexing main classes..."
    
    $classesPath = Join-Path $extractPath "BOOT-INF\classes"
    $mainClasses = @()
    
    if (Test-Path $classesPath) {
        # WRAPPED IN @() for PS 5.1 compatibility
        $classFiles = @(Get-ChildItem -Path $classesPath -Filter "*.class" -Recurse)
        $result.MainClassesFound = @($classFiles).Count
        Log-Info $logger "Found $(@($classFiles).Count) class files in BOOT-INF/classes"
        
        # Detect package structure
        $packages = @{}
        foreach ($classFile in $classFiles) {
            $relativePath = $classFile.FullName.Substring($classesPath.Length + 1)
            $packagePath = Split-Path -Parent $relativePath
            if ($packagePath) {
                $packageName = $packagePath.Replace('\', '.').Replace('/', '.')
                if (-not $packages.ContainsKey($packageName)) {
                    $packages[$packageName] = @()
                }
                $packages[$packageName] += $classFile.Name
            }
        }
        
        Log-Info $logger "Detected $(@($packages.Keys).Count) packages in main classes"
        
        # Update base package if not set
        if (-not $Context.project.basePackage -and @($packages.Keys).Count -gt 0) {
            # Find common prefix
            $sortedPackages = @($packages.Keys) | Sort-Object
            if (@($sortedPackages).Count -gt 0) {
                $firstPackage = $sortedPackages[0]
                $parts = $firstPackage -split '\.'
                if ($parts.Count -ge 2) {
                    $Context.project.basePackage = "$($parts[0]).$($parts[1])"
                    Log-Info $logger "Base package (from classes): $($Context.project.basePackage)"
                }
            }
        }
    } else {
        Log-Warning $logger "BOOT-INF/classes not found"
    }
    
    # -------------------------------------------------------------------------
    # 6. Update Context
    # -------------------------------------------------------------------------
    $Context.libraries = $libraries
    $Context.meta.currentStep = 1
    $Context.meta.status = "Discovery"
    
    # -------------------------------------------------------------------------
    # 7. Save Context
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
    Log-Info $logger "Discovery Summary:"
    Log-Info $logger "  Spring Boot:     $($result.IsSpringBootApplication)"
    Log-Info $logger "  Base Package:    $($Context.project.basePackage)"
    Log-Info $logger "  Main Class:      $($Context.project.mainClass)"
    Log-Info $logger "  Java Version:    $($Context.project.javaVersion)"
    Log-Info $logger "  Libraries:       $($result.LibrariesFound)"
    Log-Info $logger "  Main Classes:    $($result.MainClassesFound)"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step1" $result.Success
    
    return $result
}
