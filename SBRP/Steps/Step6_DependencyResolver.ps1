# ==============================================================================
# Step6_DependencyResolver.ps1 - Dependency Resolution
# Version: 4.0
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Resolves module dependencies using Class-to-Module Resolution algorithm.

.DESCRIPTION
    This step performs:
    - Stage 1: Collect ClassName -> ModuleName map
    - Stage 2: Collect binary-library classes from libs/
    - Stage 3: Scan imports, implements, extends
    - Stage 4: Detect cycles (warning only)
    - Stage 5: Generate build.gradle files
    
    v4.0 KEY CHANGES:
    - Class-to-Module Map instead of Package-based resolution
    - Analyzes implements/extends for dependencies
    - Binary-library classes extracted (not just packages)
    - Precise matching - no false positives for same-package classes
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step6DependencyResolver {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    
    $logger = New-LoggerContext -Context "Step6"
    
    Log-StepStart $logger "Step6: DependencyResolver" "Resolving module dependencies (v4.0 - Class-to-Module)"
    
    $result = @{
        Success = $true
        ModuleDependencies = @{}
        UnresolvedImports = @{}
        CyclesDetected = @()
        BuildOrder = @()
        Errors = @()
        Warnings = @()
    }
    
    $outputRoot = $Context.paths.outputRoot
    
    # =========================================================================
    # ЭТАП 1: Сбор карты ClassName -> ModuleName
    # =========================================================================
    Log-Info $logger "STAGE 1: Collecting ClassName -> ModuleName map"
    
    $modules = @($Context.modules)
    $classToModule = @{}  # "full.class.Name" -> "module-name"
    $moduleToClasses = @{}  # "module-name" -> @("class1", "class2", ...)
    
    Log-Info $logger "Processing $(@($modules).Count) modules..."
    
    foreach ($module in $modules) {
        $moduleName = $module.name
        $modulePath = Join-Path $outputRoot "$($module.path)\src\main\java"
        $moduleClasses = @{}
        
        if (Test-Path $modulePath) {
            $javaFiles = @(Get-ChildItem -Path $modulePath -Filter "*.java" -Recurse)
            
            foreach ($file in $javaFiles) {
                try {
                    $content = Read-FileUTF8 -FilePath $file.FullName
                    
                    # Extract package
                    $package = ""
                    if ($content -match 'package\s+([\w.]+)\s*;') {
                        $package = $matches[1]
                    }
                    
                    # Extract all class/interface/enum names
                    # Pattern: [modifiers] class/interface/enum ClassName
                    $classMatches = [regex]::Matches($content, 
                        '(?:(?:public|protected|private|abstract|final|static|sealed|non-sealed)\s+)*(class|interface|enum|record)\s+(\w+)', 
                        'IgnoreCase,IgnorePatternWhitespace')
                    
                    foreach ($match in $classMatches) {
                        $className = $match.Groups[2].Value
                        $fullClassName = "$package.$className"
                        
                        $classToModule[$fullClassName] = $moduleName
                        $moduleClasses[$fullClassName] = $true
                    }
                } catch { }
            }
        }
        
        $moduleToClasses[$moduleName] = @($moduleClasses.Keys)
        Log-Info $logger "  $moduleName -> $(@($moduleClasses.Keys).Count) classes"
    }
    
    Log-Info $logger "Total classes mapped: $(@($classToModule.Keys).Count)"
    
    # =========================================================================
    # ЭТАП 2: Сбор классов binary-library из libs/
    # =========================================================================
    Log-Info $logger "STAGE 2: Collecting classes from binary libraries in libs/"
    
    $binaryLibraryClasses = @{}  # "full.class.Name" -> $true
    
    $libsDir = Join-Path $outputRoot "libs"
    Log-Info $logger "Looking for libs at: $libsDir"
    
    if (Test-Path $libsDir) {
        $jarFiles = @(Get-ChildItem -Path $libsDir -Filter "*.jar")
        
        Log-Info $logger "Found $(@($jarFiles).Count) JAR files in libs/"
        
        foreach ($jarFile in $jarFiles) {
            try {
                $zipArchive = [System.IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
                
                foreach ($entry in $zipArchive.Entries) {
                    if ($entry.FullName -like "*.class") {
                        # Convert path to class name: org/javers/core/Javers.class -> org.javers.core.Javers
                        $className = $entry.FullName `
                            -replace '\.class$', '' `
                            -replace '[/\\]', '.'
                        
                        # Skip inner classes (e.g., Class$Inner) and module-info
                        if ($className -notmatch '\$' -and $className -ne 'module-info') {
                            $binaryLibraryClasses[$className] = $true
                        }
                    }
                }
                
                $zipArchive.Dispose()
            } catch {
                Log-Debug $logger "  Failed to read $($jarFile.Name)"
            }
        }
    } else {
        Log-Warning $logger "libs/ directory not found at: $libsDir"
    }
    
    Log-Info $logger "Collected $(@($binaryLibraryClasses.Keys).Count) classes from binary libraries"
    
    # =========================================================================
    # ЭТАП 3: Сканирование файлов с анализом imports, implements, extends
    # =========================================================================
    Log-Info $logger "STAGE 3: Scanning files (imports, implements, extends)"
    
    $dependencies = @{}       # moduleName -> [external dependencies]
    $unresolvedImports = @{}  # moduleName -> [unresolved imports]
    
    foreach ($module in $modules) {
        $moduleName = $module.name
        $modulePath = Join-Path $outputRoot "$($module.path)\src\main\java"
        
        # Мои классы - для Self-Resolution
        $myClasses = @($moduleToClasses[$moduleName])
        
        $externalDeps = @{}    # Внешние зависимости
        $unresolved = @{}      # Неразрешённые импорты
        $localImportsCount = 0
        $binaryImportsCount = 0
        $implementsCount = 0
        $extendsCount = 0
        
        if (Test-Path $modulePath) {
            $javaFiles = @(Get-ChildItem -Path $modulePath -Filter "*.java" -Recurse)
            
            foreach ($file in $javaFiles) {
                try {
                    $content = Read-FileUTF8 -FilePath $file.FullName
                    
                    # =========================================================
                    # 3.1. Собираем импорты в Map: SimpleName -> FullName
                    # =========================================================
                    $importMap = @{}
                    $currentPackage = ""
                    
                    if ($content -match 'package\s+([\w.]+)\s*;') {
                        $currentPackage = $matches[1]
                    }
                    
                    $importMatches = [regex]::Matches($content, '^import\s+([\w.]+)\s*;', 'Multiline')
                    
                    foreach ($match in $importMatches) {
                        $fullName = $match.Groups[1].Value
                        $simpleName = $fullName -replace '.*\.', ''
                        $importMap[$simpleName] = $fullName
                    }
                    
                    # =========================================================
                    # 3.2. Анализируем imports
                    # =========================================================
                    foreach ($match in $importMatches) {
                        $importClass = $match.Groups[1].Value
                        
                        # Skip java.*, javax.*, sun.*, com.sun.*
                        if ($importClass -match '^(java|javax|sun|com\.sun)\.') {
                            continue
                        }
                        
                        # SELF-RESOLUTION: Мой класс?
                        if ($myClasses -contains $importClass) {
                            $localImportsCount++
                            continue
                        }
                        
                        # INTERNAL: В другом модуле?
                        if ($classToModule.ContainsKey($importClass)) {
                            $depModule = $classToModule[$importClass]
                            if ($depModule -ne $moduleName) {
                                $externalDeps[$depModule] = $true
                            }
                            continue
                        }
                        
                        # BINARY-LIBRARY: В libs/?
                        if ($binaryLibraryClasses.ContainsKey($importClass)) {
                            $binaryImportsCount++
                            continue
                        }
                        
                        # UNRESOLVED
                        $unresolved[$importClass] = $true
                    }
                    
                    # =========================================================
                    # 3.3. Анализируем extends
                    # =========================================================
                    $extendsMatches = [regex]::Matches($content, 
                        'class\s+(\w+)\s+(?:extends\s+(\w+(?:\s*<[^>]+>)?)\s*)?(?:implements\s+)?', 
                        'IgnoreCase')
                    
                    foreach ($extMatch in $extendsMatches) {
                        $extendsName = $extMatch.Groups[2].Value
                        if ([string]::IsNullOrWhiteSpace($extendsName)) { continue }
                        
                        # Remove generics
                        $extendsName = $extendsName -replace '<.*>', ''
                        $extendsName = $extendsName.Trim()
                        
                        $resolvedExtends = Resolve-TypeName `
                            -TypeName $extendsName `
                            -ImportMap $importMap `
                            -CurrentPackage $currentPackage
                        
                        if ($resolvedExtends) {
                            # Skip if my class
                            if ($myClasses -contains $resolvedExtends) { continue }
                            
                            # Check internal module
                            if ($classToModule.ContainsKey($resolvedExtends)) {
                                $depModule = $classToModule[$resolvedExtends]
                                if ($depModule -ne $moduleName) {
                                    $externalDeps[$depModule] = $true
                                    $extendsCount++
                                }
                            }
                        }
                    }
                    
                    # =========================================================
                    # 3.4. Анализируем implements
                    # =========================================================
                    $implMatches = [regex]::Matches($content, 
                        'implements\s+([^{]+?)(?:\s*\{|(?:\s*extends))', 
                        'Multiline')
                    
                    foreach ($implMatch in $implMatches) {
                        $interfacesStr = $implMatch.Groups[1].Value
                        $interfaces = $interfacesStr -split ','
                        
                        foreach ($iface in $interfaces) {
                            $ifaceName = $iface.Trim()
                            if ([string]::IsNullOrWhiteSpace($ifaceName)) { continue }
                            
                            # Remove generics
                            $ifaceName = $ifaceName -replace '<.*>', ''
                            $ifaceName = $ifaceName.Trim()
                            
                            $resolvedIface = Resolve-TypeName `
                                -TypeName $ifaceName `
                                -ImportMap $importMap `
                                -CurrentPackage $currentPackage
                            
                            if ($resolvedIface) {
                                # Skip if my class
                                if ($myClasses -contains $resolvedIface) { continue }
                                
                                # Check internal module
                                if ($classToModule.ContainsKey($resolvedIface)) {
                                    $depModule = $classToModule[$resolvedIface]
                                    if ($depModule -ne $moduleName) {
                                        $externalDeps[$depModule] = $true
                                        $implementsCount++
                                    }
                                }
                            }
                        }
                    }
                    
                } catch { }
            }
        }
        
        $dependencies[$moduleName] = @($externalDeps.Keys)
        $unresolvedImports[$moduleName] = @($unresolved.Keys)
        
        Log-Info $logger "  ${moduleName}:"
        Log-Info $logger "    Local imports:      $localImportsCount"
        Log-Info $logger "    Binary imports:     $binaryImportsCount"
        Log-Info $logger "    Implements deps:    $implementsCount"
        Log-Info $logger "    Extends deps:       $extendsCount"
        Log-Info $logger "    External deps:      $(@($externalDeps.Keys).Count) [$(@($externalDeps.Keys) -join ', ')]"
        Log-Info $logger "    Unresolved imports: $(@($unresolved.Keys).Count)"
    }
    
    # =========================================================================
    # ЭТАП 4: Обнаружение циклов (только предупреждение)
    # =========================================================================
    Log-Info $logger "STAGE 4: Detecting cycles"
    
    $cycles = @()
    $visited = @{}
    
    foreach ($modA in $dependencies.Keys) {
        foreach ($modB in $dependencies[$modA]) {
            if ($dependencies.ContainsKey($modB)) {
                if ($dependencies[$modB] -contains $modA) {
                    $key = @($modA, $modB | Sort-Object) -join "|"
                    
                    if (-not $visited.ContainsKey($key)) {
                        $cycles += ,@($modA, $modB)
                        $visited[$key] = $true
                        
                        Log-Warning $logger "  CYCLE: $modA <-> $modB"
                    }
                }
            }
        }
    }
    
    $result.CyclesDetected = $cycles
    
    if (@($cycles).Count -gt 0) {
        Log-Warning $logger "Detected $(@($cycles).Count) cycles - may require manual fix"
    }
    
    # =========================================================================
    # ЭТАП 5: Генерация build.gradle
    # =========================================================================
    Log-Info $logger "STAGE 5: Generating build.gradle files"
    
    # Log Java version being used
    Log-Info $logger "Using Java version: $($Context.project.javaVersion)"
    Log-Info $logger "Using Spring Boot version: $($Context.build.springBootVersion)"
    
    # Собираем список всех внутренних модулей (кроме app-main)
    $allInternalModules = @($modules | Where-Object { $_.name -ne "app-main" } | ForEach-Object { $_.name })
    
    Log-Info $logger "Internal modules (for app-main): $($allInternalModules -join ', ')"
    
    foreach ($module in $modules) {
        $moduleName = $module.name
        $modulePath = Join-Path $outputRoot $module.path
        $buildGradlePath = Join-Path $modulePath "build.gradle"
        
        $isMain = ($moduleName -eq "app-main")
        
        # Получаем зависимости из импортов
        $importDeps = @()
        if ($dependencies.ContainsKey($moduleName)) {
            $importDeps = @($dependencies[$moduleName])
        }
        
        # Для app-main: зависит от ВСЕХ внутренних модулей
        # Для других модулей: только зависимости из импортов
        if ($isMain) {
            $moduleDeps = $allInternalModules
            Log-Info $logger "  ${moduleName}: depends on ALL internal modules ($(@($moduleDeps).Count))"
        } else {
            $moduleDeps = $importDeps
            Log-Info $logger "  ${moduleName}: deps from analysis ($(@($moduleDeps).Count))"
        }
        
        # Получаем unresolved imports
        $moduleUnresolved = @()
        if ($unresolvedImports.ContainsKey($moduleName)) {
            $moduleUnresolved = @($unresolvedImports[$moduleName])
        }
        
        # Get mainClass for app-main
        $mainClassParam = ""
        if ($isMain) {
            if ($module.mainClass) {
                $mainClassParam = $module.mainClass
            } elseif ($Context.project.mainClass) {
                $mainClassParam = $Context.project.mainClass
            }
            
            if (-not $mainClassParam) {
                Log-Warning $logger "No mainClass found for app-main"
            }
        }
        
        # Generate build.gradle
        $buildContent = New-ModuleBuildGradleV40 `
            -ModuleDependencies $moduleDeps `
            -UnresolvedImports $moduleUnresolved `
            -IsMainModule $isMain `
            -SpringBootVersion $Context.build.springBootVersion `
            -MainClass $mainClassParam `
            -JavaVersion $Context.project.javaVersion
        
        Write-FileUTF8NoBOM -FilePath $buildGradlePath -Content $buildContent
        
        Log-Info $logger "  Generated: $moduleName (deps=$(@($moduleDeps).Count), unresolved=$(@($moduleUnresolved).Count))"
    }
    
    # -------------------------------------------------------------------------
    # Update Context
    # -------------------------------------------------------------------------
    $result.ModuleDependencies = $dependencies
    $result.UnresolvedImports = $unresolvedImports
    
    # Update module dependencies in context
    foreach ($module in $modules) {
        $moduleName = $module.name
        
        if ($moduleName -eq "app-main") {
            $module.dependencies = $allInternalModules
        } elseif ($dependencies.ContainsKey($moduleName)) {
            $module.dependencies = @($dependencies[$moduleName])
        }
    }
    
    $Context.modules = $modules
    $Context.meta.currentStep = 6
    $Context.meta.status = "Completed"
    
    # Save final context
    $contextPath = Join-Path $Context.paths.tempRoot "context.json"
    
    try {
        $json = $Context | ConvertTo-Json -Depth 10
        Write-FileUTF8NoBOM -FilePath $contextPath -Content $json
    } catch { }
    
    # -------------------------------------------------------------------------
    # Summary
    # -------------------------------------------------------------------------
    Log-Info $logger "----------------------------------------------"
    Log-Info $logger "Dependency Resolution Summary (v4.0):"
    Log-Info $logger "  Total classes:     $(@($classToModule.Keys).Count)"
    Log-Info $logger "  Binary classes:    $(@($binaryLibraryClasses.Keys).Count)"
    Log-Info $logger "  Modules:           $(@($modules).Count)"
    Log-Info $logger "  Internal modules:  $(@($allInternalModules).Count) -> app-main"
    Log-Info $logger "  Cycles detected:   $(@($cycles).Count)"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step6" $result.Success
    
    return $result
}

# ==============================================================================
# HELPER: Resolve-TypeName
# ==============================================================================

function Resolve-TypeName {
    param(
        [Parameter(Mandatory = $false)]
        [string]$TypeName,
        
        [Parameter(Mandatory = $false)]
        [hashtable]$ImportMap = @{},
        
        [Parameter(Mandatory = $false)]
        [string]$CurrentPackage = ""
    )
    
    if ([string]::IsNullOrWhiteSpace($TypeName)) { 
        return $null 
    }
    
    # Clean up type name
    $TypeName = $TypeName.Trim()
    
    # Already FQN (contains dot)
    if ($TypeName -match '\.') {
        return $TypeName
    }
    
    # Check imports
    if ($ImportMap.ContainsKey($TypeName)) {
        return $ImportMap[$TypeName]
    }
    
    # Same package (no import needed)
    if (-not [string]::IsNullOrWhiteSpace($CurrentPackage)) {
        return "$CurrentPackage.$TypeName"
    }
    
    return $null
}

# ==============================================================================
# HELPER: New-ModuleBuildGradleV40
# ==============================================================================

function New-ModuleBuildGradleV40 {
    param(
        [array]$ModuleDependencies = @(),
        [array]$UnresolvedImports = @(),
        [bool]$IsMainModule = $false,
        [string]$SpringBootVersion = "2.7.0",
        [string]$MainClass = "",
        [string]$JavaVersion = "1.8"
    )
    
    # Normalize Java version for Gradle
    $gradleJavaVersion = $JavaVersion
    if (-not $gradleJavaVersion) {
        $gradleJavaVersion = "1.8"
    }
    
    $sb = New-Object System.Text.StringBuilder
    
    # =========================================================================
    # UNRESOLVED IMPORTS
    # =========================================================================
    if (@($UnresolvedImports).Count -gt 0) {
        [void]$sb.AppendLine("// ====================================================================")
        [void]$sb.AppendLine("// UNRESOLVED IMPORTS (require manual dependency resolution):")
        [void]$sb.AppendLine("// ====================================================================")
        foreach ($imp in @($UnresolvedImports | Sort-Object)) {
            [void]$sb.AppendLine("//   import $imp")
        }
        [void]$sb.AppendLine("// ====================================================================")
        [void]$sb.AppendLine("")
    }
    
    # =========================================================================
    # PLUGINS
    # =========================================================================
    if ($IsMainModule) {
        [void]$sb.AppendLine("plugins {")
        [void]$sb.AppendLine("    id 'org.springframework.boot'")
        [void]$sb.AppendLine("    id 'io.spring.dependency-management'")
        [void]$sb.AppendLine("    id 'java'")
        [void]$sb.AppendLine("}")
    } else {
        [void]$sb.AppendLine("plugins {")
        [void]$sb.AppendLine("    id 'java'")
        [void]$sb.AppendLine("    id 'io.spring.dependency-management'")
        [void]$sb.AppendLine("}")
    }
    [void]$sb.AppendLine("")
    
    # =========================================================================
    # JAVA VERSION
    # =========================================================================
    [void]$sb.AppendLine("java {")
    [void]$sb.AppendLine("    sourceCompatibility = '$gradleJavaVersion'")
    [void]$sb.AppendLine("    targetCompatibility = '$gradleJavaVersion'")
    [void]$sb.AppendLine("}")
    [void]$sb.AppendLine("")
    
    # =========================================================================
    # REPOSITORIES
    # =========================================================================
    [void]$sb.AppendLine("repositories {")
    [void]$sb.AppendLine("    mavenCentral()")
    [void]$sb.AppendLine("    mavenLocal()")
    [void]$sb.AppendLine("}")
    [void]$sb.AppendLine("")
    
    # =========================================================================
    # DEPENDENCIES
    # =========================================================================
    [void]$sb.AppendLine("dependencies {")
    
    # Internal module dependencies
    if (@($ModuleDependencies).Count -gt 0) {
        [void]$sb.AppendLine("    // Internal modules")
        foreach ($dep in @($ModuleDependencies | Sort-Object)) {
            [void]$sb.AppendLine("    implementation project(':$dep')")
        }
        [void]$sb.AppendLine("")
    }
    
    # External dependencies from libs/
    [void]$sb.AppendLine("    // External dependencies from libs/")
    [void]$sb.AppendLine("    implementation fileTree(dir: `"`${project.rootDir}/libs`", include: ['*.jar'])")
    
    # Spring Boot (only for main module)
    if ($IsMainModule) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("    // Spring Boot")
        [void]$sb.AppendLine("    implementation 'org.springframework.boot:spring-boot-starter'")
        [void]$sb.AppendLine("    implementation 'org.springframework.boot:spring-boot-starter-web'")
    }
    
    [void]$sb.AppendLine("}")
    [void]$sb.AppendLine("")
    
    # =========================================================================
    # BOOTJAR CONFIGURATION (only for main module)
    # =========================================================================
    if ($IsMainModule) {
        [void]$sb.AppendLine("// BootJar configuration")
        [void]$sb.AppendLine("bootJar {")
        [void]$sb.AppendLine("    // Handle duplicates when same JAR appears from multiple sources")
        [void]$sb.AppendLine("    duplicatesStrategy = DuplicatesStrategy.EXCLUDE")
        [void]$sb.AppendLine("    ")
        
        if ($MainClass) {
            if ($SpringBootVersion -match '^3\.') {
                [void]$sb.AppendLine("    mainClass.set('$MainClass')")
            } else {
                [void]$sb.AppendLine("    mainClassName = '$MainClass'")
            }
        }
        [void]$sb.AppendLine("}")
        [void]$sb.AppendLine("")
        
        # BootRun configuration
        if ($MainClass) {
            [void]$sb.AppendLine("bootRun {")
            if ($SpringBootVersion -match '^3\.') {
                [void]$sb.AppendLine("    mainClass.set('$MainClass')")
            } else {
                [void]$sb.AppendLine("    main = '$MainClass'")
            }
            [void]$sb.AppendLine("}")
            [void]$sb.AppendLine("")
        }
        
        # SpringBoot mainClass for 2.7.x
        if ($MainClass -and $SpringBootVersion -match '^2\.7') {
            [void]$sb.AppendLine("springBoot {")
            [void]$sb.AppendLine("    mainClass = '$MainClass'")
            [void]$sb.AppendLine("}")
            [void]$sb.AppendLine("")
        }
    }
    
    return $sb.ToString()
}
