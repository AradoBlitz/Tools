# ==============================================================================
# Gradle.ps1 - Gradle utilities for SBRP Pipeline
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

# ==============================================================================
# CONSTANTS
# ==============================================================================
# Default values for Spring Boot compatibility (used as fallback)
$SB_MIN_JAVA = "1.8"
$SB_MAX_JAVA = "17"
$SB_GRADLE = "7.6.3"
$SB_DEP_MGMT = "1.1.4"

# ==============================================================================
# SPRING BOOT VERSION COMPATIBILITY TABLE
# ==============================================================================
# Source: https://docs.spring.io/spring-boot/docs/current/reference/html/getting-started.html
#
# | Spring Boot | Min Java | Max Java | Min Gradle | Notes              |
# |-------------|----------|----------|------------|--------------------|
# | 1.5.x       | 6        | 8        | 2.9        | Legacy             |
# | 2.0.x       | 8        | 8        | 4.0        | Java 9+ support    |
# | 2.1.x       | 8        | 11       | 4.4        |                    |
# | 2.2.x       | 8        | 11       | 5.6        |                    |
# | 2.3.x       | 8        | 11       | 6.3        |                    |
# | 2.4.x       | 8        | 11       | 6.3        |                    |
# | 2.5.x       | 8        | 11       | 6.8        |                    |
# | 2.6.x       | 8        | 17       | 6.8        | Java 17 support    |
# | 2.7.x       | 8        | 17       | 7.5        | LTS                |
# | 3.0.x       | 17       | 17       | 7.5        | Java 17 required   |
# | 3.1.x       | 17       | 20       | 7.5        |                    |
# | 3.2.x       | 17       | 21       | 8.0        | Java 21 support    |
# | 3.3.x       | 17       | 21       | 8.5        |                    |
# ==============================================================================

function Get-SpringBootRequirements {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BootVersion
    )
    
    # Extract major.minor version
    $versionParts = $BootVersion -split '[.\-]'
    $major = 0
    $minor = 0
    
    if ($versionParts.Count -ge 1) {
        [int]::TryParse($versionParts[0], [ref]$major) | Out-Null
    }
    if ($versionParts.Count -ge 2) {
        [int]::TryParse($versionParts[1], [ref]$minor) | Out-Null
    }
    
    $result = @{
        MinJava = "1.8"
        MaxJava = "17"
        Gradle = "7.6.3"
        DependencyManagement = "1.1.4"
    }
    
    # Spring Boot 1.x
    if ($major -eq 1) {
        $result.MinJava = "1.6"
        $result.MaxJava = "1.8"
        $result.Gradle = "4.10.3"
        $result.DependencyManagement = "1.0.11.RELEASE"
    }
    # Spring Boot 2.0
    elseif ($major -eq 2 -and $minor -eq 0) {
        $result.MinJava = "1.8"
        $result.MaxJava = "1.8"
        $result.Gradle = "5.6.4"
        $result.DependencyManagement = "1.0.11.RELEASE"
    }
    # Spring Boot 2.1
    elseif ($major -eq 2 -and $minor -eq 1) {
        $result.MinJava = "1.8"
        $result.MaxJava = "11"
        $result.Gradle = "5.6.4"
        $result.DependencyManagement = "1.0.11.RELEASE"
    }
    # Spring Boot 2.2
    elseif ($major -eq 2 -and $minor -eq 2) {
        $result.MinJava = "1.8"
        $result.MaxJava = "11"
        $result.Gradle = "6.9.4"
        $result.DependencyManagement = "1.0.11.RELEASE"
    }
    # Spring Boot 2.3
    elseif ($major -eq 2 -and $minor -eq 3) {
        $result.MinJava = "1.8"
        $result.MaxJava = "11"
        $result.Gradle = "6.9.4"
        $result.DependencyManagement = "1.0.11.RELEASE"
    }
    # Spring Boot 2.4 - 2.5
    elseif ($major -eq 2 -and ($minor -eq 4 -or $minor -eq 5)) {
        $result.MinJava = "1.8"
        $result.MaxJava = "11"
        $result.Gradle = "7.6.3"
        $result.DependencyManagement = "1.0.15.RELEASE"
    }
    # Spring Boot 2.6 - 2.7
    elseif ($major -eq 2 -and ($minor -ge 6)) {
        $result.MinJava = "1.8"
        $result.MaxJava = "17"
        $result.Gradle = "7.6.3"
        $result.DependencyManagement = "1.1.4"
    }
    # Spring Boot 3.0 - 3.1
    elseif ($major -eq 3 -and ($minor -eq 0 -or $minor -eq 1)) {
        $result.MinJava = "17"
        $result.MaxJava = "20"
        $result.Gradle = "8.5"
        $result.DependencyManagement = "1.1.4"
    }
    # Spring Boot 3.2+
    elseif ($major -eq 3 -and $minor -ge 2) {
        $result.MinJava = "17"
        $result.MaxJava = "21"
        $result.Gradle = "8.5"
        $result.DependencyManagement = "1.1.4"
    }
    
    return $result
}

function Invoke-GradleCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectPath,
        
        [Parameter(Mandatory = $false)]
        [string]$Command = "build",
        
        [Parameter(Mandatory = $false)]
        [array]$Arguments = @(),
        
        [Parameter(Mandatory = $false)]
        [int]$TimeoutSeconds = 600,
        
        [Parameter(Mandatory = $false)]
        $Logger = $null
    )
    
    $gradlew = Join-Path $ProjectPath "gradlew.bat"
    $gradlewUnix = Join-Path $ProjectPath "gradlew"
    
    if (Test-Path $gradlew) {
        $gradleCmd = $gradlew
    } elseif (Test-Path $gradlewUnix) {
        $gradleCmd = $gradlewUnix
    } else {
        $gradleCmd = "gradle"
    }
    
    $allArgs = @($Command) + $Arguments
    $argsString = $allArgs -join " "
    
    $actualCommand = $gradleCmd
    $actualArguments = $argsString
    
    if ($gradleCmd -match '\.(bat|cmd)$') {
        $actualCommand = "cmd.exe"
        $actualArguments = "/c `"$gradleCmd`" $argsString"
    }
    
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $actualCommand
    $psi.Arguments = $actualArguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $ProjectPath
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
        
        $timedOut = $false
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try { $process.Kill() } catch { }
        }
        
        $process.WaitForExit()
        
        $output = $outputBuilder.ToString()
        $errors = $errorBuilder.ToString()
        $exitCode = $process.ExitCode
        
        Unregister-Event -SourceIdentifier $outputEvent.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errorEvent.Name -ErrorAction SilentlyContinue
        
        return @{
            Success = ($exitCode -eq 0 -and -not $timedOut)
            ExitCode = $exitCode
            Output = $output
            Error = $errors
            TimedOut = $timedOut
        }
        
    } catch {
        Unregister-Event -SourceIdentifier $outputEvent.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errorEvent.Name -ErrorAction SilentlyContinue
        
        return @{
            Success = $false
            ExitCode = -1
            Output = ""
            Error = $_.Exception.Message
            TimedOut = $false
        }
    }
}

function New-RootBuildGradle {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectGroup,
        
        [Parameter(Mandatory = $false)]
        [string]$ProjectVersion = "0.0.1-SNAPSHOT",
        
        [Parameter(Mandatory = $false)]
        [string]$JavaVersion = "1.8",
        
        [Parameter(Mandatory = $false)]
        [string]$SpringBootVersion = "2.7.0",
        
        [Parameter(Mandatory = $false)]
        [string]$DependencyManagementVersion = "1.1.4"
    )
    
    $content = @"
plugins {
    id 'java'
    id 'org.springframework.boot' version '$SpringBootVersion' apply false
    id 'io.spring.dependency-management' version '$DependencyManagementVersion' apply false
}

allprojects {
    group = '$ProjectGroup'
    version = '$ProjectVersion'
    
    repositories {
        mavenCentral()
        mavenLocal()
    }
}

subprojects {
    apply plugin: 'java'
    apply plugin: 'io.spring.dependency-management'
    
    java {
        sourceCompatibility = '$JavaVersion'
        targetCompatibility = '$JavaVersion'
    }
    
    tasks.withType(JavaCompile) {
        options.encoding = 'UTF-8'
    }
    
    dependencyManagement {
        imports {
            mavenBom "org.springframework.boot:spring-boot-dependencies:$SpringBootVersion"
        }
    }
}
"@
    
    return $content
}

function New-ModuleBuildGradle {
    param(
        [Parameter(Mandatory = $false)]
        [array]$ModuleDependencies = @(),
        
        [Parameter(Mandatory = $false)]
        [array]$ExternalDependencies = @(),
        
        [Parameter(Mandatory = $false)]
        [bool]$IsMainModule = $false,
        
        [Parameter(Mandatory = $false)]
        [string]$SpringBootVersion = "2.7.0",
        
        [Parameter(Mandatory = $false)]
        [string]$MainClass = "",
        
        [Parameter(Mandatory = $false)]
        [array]$CyclicDependencies = @()
    )
    
    $sb = New-Object System.Text.StringBuilder
    
    if ($IsMainModule) {
        [void]$sb.AppendLine("plugins {")
        [void]$sb.AppendLine("    id 'org.springframework.boot' version '$SpringBootVersion'")
        [void]$sb.AppendLine("}")
        [void]$sb.AppendLine("")
        
        if ($MainClass) {
            # Determine mainClass syntax based on Spring Boot version
            $bootMajor = 0
            $bootMinor = 0
            $versionParts = $SpringBootVersion -split '[.\-]'
            if ($versionParts.Count -ge 1) {
                [int]::TryParse($versionParts[0], [ref]$bootMajor) | Out-Null
            }
            if ($versionParts.Count -ge 2) {
                [int]::TryParse($versionParts[1], [ref]$bootMinor) | Out-Null
            }
            
            if ($bootMajor -ge 3 -or ($bootMajor -eq 2 -and $bootMinor -ge 7)) {
                # Spring Boot 2.7+ syntax
                [void]$sb.AppendLine("springBoot {")
                [void]$sb.AppendLine("    mainClass = '$MainClass'")
                [void]$sb.AppendLine("}")
            } else {
                # Spring Boot 2.0-2.6 and 1.x - need BOTH for bootRun and bootJar
                [void]$sb.AppendLine("mainClassName = '$MainClass'")
                [void]$sb.AppendLine("")
                [void]$sb.AppendLine("bootJar {")
                [void]$sb.AppendLine("    mainClassName = '$MainClass'")
                [void]$sb.AppendLine("}")
            }
            [void]$sb.AppendLine("")
        }
    }
    
    [void]$sb.AppendLine("dependencies {")
    
    # Filter out cyclic dependencies
    foreach ($dep in $ModuleDependencies) {
        $isCyclic = $false
        foreach ($cycle in $CyclicDependencies) {
            if (@($cycle) -contains $dep) {
                $isCyclic = $true
                break
            }
        }
        if (-not $isCyclic) {
            [void]$sb.AppendLine("    implementation project(':$dep')")
        }
    }
    
    foreach ($dep in $ExternalDependencies) {
        [void]$sb.AppendLine("    implementation '$dep'")
    }
    
    [void]$sb.AppendLine("}")
    
    return $sb.ToString()
}

function New-SettingsGradle {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectName,
        
        [Parameter(Mandatory = $false)]
        [array]$Modules = @()
    )
    
    $sb = New-Object System.Text.StringBuilder
    
    [void]$sb.AppendLine("rootProject.name = '$ProjectName'")
    [void]$sb.AppendLine("")
    
    foreach ($module in $Modules) {
        [void]$sb.AppendLine("include '$module'")
    }
    
    return $sb.ToString()
}

function New-GradleProperties {
    param(
        [Parameter(Mandatory = $false)]
        [string]$GradleVersion = "7.6.3",
        
        [Parameter(Mandatory = $false)]
        [bool]$EnableParallelBuild = $true,
        
        [Parameter(Mandatory = $false)]
        [bool]$EnableBuildCache = $true
    )
    
    $sb = New-Object System.Text.StringBuilder
    
    [void]$sb.AppendLine("org.gradle.jvmargs=-Xmx2g -XX:+HeapDumpOnOutOfMemoryError")
    
    if ($EnableParallelBuild) {
        [void]$sb.AppendLine("org.gradle.parallel=true")
    }
    
    if ($EnableBuildCache) {
        [void]$sb.AppendLine("org.gradle.caching=true")
    }
    
    [void]$sb.AppendLine("org.gradle.warning.mode=all")
    
    return $sb.ToString()
}

function New-GradleWrapper {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectPath,
        
        [Parameter(Mandatory = $false)]
        [string]$GradleVersion = "7.6.3"
    )
    
    $wrapperDir = Join-Path $ProjectPath "gradle\wrapper"
    New-Item -Path $wrapperDir -ItemType Directory -Force | Out-Null
    
    $wrapperProps = @"
distributionBase=GRADLE_USER_HOME
distributionPath=wrapper/dists
distributionUrl=https\://services.gradle.org/distributions/gradle-$GradleVersion-bin.zip
zipStoreBase=GRADLE_USER_HOME
zipStorePath=wrapper/dists
"@
    
    $propsPath = Join-Path $wrapperDir "gradle-wrapper.properties"
    Write-FileUTF8NoBOM -FilePath $propsPath -Content $wrapperProps
    
    $gradlewBat = @"
@rem Gradle startup script for Windows
@if "%OS%"=="Windows_NT" setlocal
set DIRNAME=%~dp0
if "%DIRNAME%"=="" set DIRNAME=.
set APP_BASE_NAME=%~n0
set APP_HOME=%DIRNAME%
set DEFAULT_JVM_OPTS="-Xmx64m" "-Xms64m"
set JAVA_EXE=java.exe
%JAVA_EXE% -version >NUL 2>&1
if "%ERRORLEVEL%" == "0" goto execute
goto fail
:execute
set CLASSPATH=%APP_HOME%\gradle\wrapper\gradle-wrapper.jar
"%JAVA_EXE%" %DEFAULT_JVM_OPTS% %JAVA_OPTS% %GRADLE_OPTS% "-Dorg.gradle.appname=%APP_BASE_NAME%" -classpath "%CLASSPATH%" org.gradle.wrapper.GradleWrapperMain %*
:end
if "%ERRORLEVEL%"=="0" goto mainEnd
:fail
exit /b 1
:mainEnd
if "%OS%"=="Windows_NT" endlocal
:omega
"@
    
    $gradlewPath = Join-Path $ProjectPath "gradlew.bat"
    Write-FileUTF8NoBOM -FilePath $gradlewPath -Content $gradlewBat
    
    return @{
        Success = $true
        WrapperPath = $wrapperDir
    }
}

function Find-DependencyCycles {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Dependencies
    )
    
    $cycles = @()
    $visited = @{}
    
    # Инициализация
    foreach ($node in $Dependencies.Keys) {
        $visited[$node] = 0  # 0 = не посещён, 1 = в процессе, 2 = завершён
    }
    
    # Для каждого узла выполняем DFS
    foreach ($startNode in $Dependencies.Keys) {
        if ($visited[$startNode] -ne 0) { continue }
        
        # Стек для DFS: каждый элемент = (узел, путь)
        $stack = @()
        $stack += ,@($startNode, @($startNode))
        
        while (@($stack).Count -gt 0) {
            $currentItem = $stack[@($stack).Count - 1]
            $stack = @($stack | Select-Object -SkipLast 1)
            
            $node = $currentItem[0]
            $path = $currentItem[1]
            
            if ($visited[$node] -eq 1) {
                # Уже в процессе - нашли цикл
                $cycleStart = [array]::IndexOf($path, $node)
                if ($cycleStart -ge 0) {
                    $cycle = $path[$cycleStart..($path.Length - 1)]
                    # Проверяем, что это реальный цикл (длина >= 2)
                    if (@($cycle).Count -ge 2) {
                        $cycles += ,$cycle
                    }
                }
                $visited[$node] = 2
                continue
            }
            
            if ($visited[$node] -eq 2) {
                continue
            }
            
            $visited[$node] = 1
            
            # Добавляем текущий узел обратно в стек для обработки возврата
            $stack += ,@($node, $path)
            
            # Добавляем все зависимости
            $deps = @()
            if ($Dependencies.ContainsKey($node)) {
                $deps = @($Dependencies[$node])
            }
            
            foreach ($dep in $deps) {
                if ($visited[$dep] -eq 1) {
                    # Нашли цикл!
                    $cycleStart = [array]::IndexOf($path, $dep)
                    if ($cycleStart -ge 0) {
                        $cycle = $path[$cycleStart..($path.Length - 1)]
                        if (@($cycle).Count -ge 2) {
                            $cycles += ,$cycle
                        }
                    }
                } elseif ($visited[$dep] -eq 0) {
                    $newPath = $path + $dep
                    $stack += ,@($dep, $newPath)
                }
            }
        }
    }
    
    return $cycles
}

function Get-TopologicalOrder {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Dependencies
    )
    
    $inDegree = @{}
    $result = @()
    $queue = @()
    
    foreach ($node in $Dependencies.Keys) {
        if (-not $inDegree.ContainsKey($node)) { $inDegree[$node] = 0 }
        $deps = @($Dependencies[$node])
        foreach ($dep in $deps) {
            if (-not $inDegree.ContainsKey($dep)) { $inDegree[$dep] = 0 }
        }
    }
    
    foreach ($node in $Dependencies.Keys) {
        $deps = @($Dependencies[$node])
        foreach ($dep in $deps) { $inDegree[$dep]++ }
    }
    
    foreach ($node in $inDegree.Keys) {
        if ($inDegree[$node] -eq 0) { $queue += $node }
    }
    
    while (@($queue).Count -gt 0) {
        $node = $queue[0]
        $queue = @($queue | Select-Object -Skip 1)
        $result += $node
        
        if ($Dependencies.ContainsKey($node)) {
            $deps = @($Dependencies[$node])
            foreach ($dep in $deps) {
                $inDegree[$dep]--
                if ($inDegree[$dep] -eq 0) { $queue += $dep }
            }
        }
    }
    
    return @{
        Order = $result
        HasCycle = (@($result).Count -ne @($inDegree.Keys).Count)
    }
}
