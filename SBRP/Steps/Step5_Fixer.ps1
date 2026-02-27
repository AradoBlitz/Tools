# ==============================================================================
# Step5_Fixer.ps1 - Code Fixer
# Version: 2.5
# Compatible: PowerShell 5.1+
# ==============================================================================

<#
.SYNOPSIS
    Fixes common decompilation issues.

.DESCRIPTION
    This step performs:
    - Category 1: Normalization (collapse line breaks before dots)
    - Category 2: Targeted fixes (Velocity, Scheduler, InteractionConverter, etc.)
    
    Based on TZ_v3.1 Section 6 "STEP 5: CODE FIXER"
#>

# ==============================================================================
# MAIN FUNCTION
# ==============================================================================

function Invoke-Step5Fixer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
    
    # Import utilities
    $scriptDir = $PSScriptRoot
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\Logger.ps1")
    . (Join-Path (Split-Path -Parent $scriptDir) "Utils\FileSystem.ps1")
    
    $logger = New-LoggerContext -Context "Step5"
    
    Log-StepStart $logger "Step5: Fixer" "Fixing decompilation issues"
    
    $result = @{
        Success = $true
        FilesProcessed = 0
        FilesFixed = 0
        Errors = @()
        Warnings = @()
    }
    
    $outputRoot = $Context.paths.outputRoot
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $nl = [Environment]::NewLine
    
    # WRAPPED IN @() for PS 5.1 compatibility
    $javaFiles = @(Get-ChildItem -Path $outputRoot -Filter "*.java" -Recurse)
    
    Log-Info $logger "Found $(@($javaFiles).Count) Java files to process"
    
    foreach ($file in $javaFiles) {
        $c = [System.IO.File]::ReadAllText($file.FullName)
        $h = $false
        
        # ========================================
        # КАТЕГОРИЯ 1: СХЛОПЫВАНИЕ (НОРМАЛИЗАЦИЯ)
        # ========================================
        # Убираем переносы строк перед точками в цепочках вызовов
        if ($c -match '\r?\n\s*\.') {
            $c = [regex]::Replace($c, '(?m)\r?\n\s*\.', '.')
            $h = $true
        }
        
        # ========================================
        # КАТЕГОРИЯ 2: ЦЕЛЕВЫЕ ФИКСЫ
        # ========================================
        
        # 2.1. VELOCITY EXCEPTION HANDLING
        if ($file.Name -match "Velocity") {
            # Фикс для любого .init(), если он не в try
            if ($c -match '\w+\.init\(\);' -and $c -notmatch 'try\s*\{.*?\.init\(\)') {
                $c = [regex]::Replace($c, '(\w+)\.init\(\);', 
                    'try { $1.init(); } catch (Exception e) { throw new RuntimeException(e); }')
                $h = $true
            }
            
            # Фикс для template.merge
            if ($c -match 'template\.merge\(') {
                $c = [regex]::Replace($c, '(template\.merge\(.*?\);)', 
                    'try { $1 } catch (Exception e) { throw new RuntimeException(e); }')
                $h = $true
            }
            
            # Фикс для getTemplate
            if ($c -match 'velocityEngine\.getTemplate') {
                $c = [regex]::Replace($c, 'return\s+(.*?velocityEngine\.getTemplate\(.*?\);)', 
                    'try { return $1 } catch (Exception e) { throw new RuntimeException(e); }')
                $h = $true
            }
            
            if ($h) { 
                Log-Info $logger "  [FIXED] Velocity Exception handling in $($file.Name)"
            }
        }
        
        # 2.2. SCHEDULER LIST CAST
        if ($file.Name -eq "SchedulerRequestGenerator.java") {
            # Сначала чистим логгер, если он сломался
            $c = $c.Replace('LOG = (List)', 'LOG =')
            
            # Вставляем (List) каст
            if ($c -match 'List<SchedulerReceiverCommand>\s+commands\s*=') {
                $c = $c -replace '(List<SchedulerReceiverCommand>\s+commands\s*=\s*)', '$1(List) '
                $h = $true
                Log-Info $logger "  [FIXED] List cast in $($file.Name)"
            }
        }
        
        # 2.3. INTERACTION CONVERTER (Duplicate variable statistic)
        if ($file.Name -eq "InteractionConverter.java") {
            # Убираем дублирующее объявление String statistic = 
            $c = $c -replace 'String statistic\s*=', 'statistic ='
            
            # Добавляем объявление в начале метода toStatus
            $methodPattern = '(?s)((?:static String|public InteractionStatusDto)\s+toStatus\(.*?\{)'
            if ($c -match $methodPattern) {
                $header = $Matches[0]
                $c = $c.Replace($header, $header + $nl + "        String statistic = null;")
                $h = $true
                Log-Info $logger "  [FIXED] Duplicate variable in $($file.Name)"
            }
        }
        
        # 2.4. SETTINGS BASED HANDLER LOADER (Annotation cast)
        if ($c -match 'getAnnotation\(AllowedModules\.class\)') {
            $c = $c -replace '=\s*(.*?)\.getAnnotation\(AllowedModules\.class\)', 
                '= (AllowedModules) $1.getAnnotation(AllowedModules.class)'
            $h = $true
            Log-Info $logger "  [FIXED] Annotation cast in $($file.Name)"
        }
        
        # 2.5. L-VALUE FIX (7 = ...)
        if ($c -match '(?m)^\s*\d+\s*=') {
            $c = [regex]::Replace($c, '(?m)^(\s*)(\d+)(\s*=)', '$1Object var$2 =')
            $h = $true
            Log-Info $logger "  [FIXED] L-Value in $($file.Name)"
        }
        
        # ========================================
        # СОХРАНЕНИЕ
        # ========================================
        if ($h) {
            [System.IO.File]::WriteAllText($file.FullName, $c, $utf8)
            $result.FilesFixed++
        }
        
        $result.FilesProcessed++
    }
    
    # -------------------------------------------------------------------------
    # Update Context
    # -------------------------------------------------------------------------
    $Context.meta.currentStep = 5
    $Context.meta.status = "Fixer"
    
    # Save Context
    $contextPath = Join-Path $Context.paths.tempRoot "context.json"
    
    try {
        $json = $Context | ConvertTo-Json -Depth 10
        Write-FileUTF8NoBOM -FilePath $contextPath -Content $json
    } catch { }
    
    # -------------------------------------------------------------------------
    # Summary
    # -------------------------------------------------------------------------
    Log-Info $logger "----------------------------------------------"
    Log-Info $logger "Fixer Summary:"
    Log-Info $logger "  Files Processed:   $($result.FilesProcessed)"
    Log-Info $logger "  Files Fixed:       $($result.FilesFixed)"
    Log-Info $logger "----------------------------------------------"
    
    Log-StepEnd $logger "Step5" $result.Success
    
    return $result
}
