# ==============================================================================
# Logger.ps1 - Logging utilities for SBRP Pipeline
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

$script:LogFilePath = $null
$script:CurrentLogLevel = "INFO"
$script:LogStartTime = $null

$script:LogLevelPriority = @{
    "DEBUG"   = 0
    "INFO"    = 1
    "WARNING" = 2
    "ERROR"   = 3
    "NONE"    = 4
}

function Initialize-Logger {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogPath,
        
        [Parameter(Mandatory = $false)]
        [ValidateSet("DEBUG", "INFO", "WARNING", "ERROR", "NONE")]
        [string]$LogLevel = "INFO"
    )
    
    $script:CurrentLogLevel = $LogLevel
    $script:LogStartTime = Get-Date -Format "yyyyMMdd_HHmmss"
    
    $logDir = Split-Path -Parent $LogPath
    if ($logDir -and -not (Test-Path $logDir)) {
        New-Item -Path $logDir -ItemType Directory -Force | Out-Null
    }
    
    $script:LogFilePath = Join-Path $LogPath "pipeline_$($script:LogStartTime).log"
    
    $header = "=" * 60
    Write-LogRaw -Message $header
    Write-LogRaw -Message "SBRP Pipeline Log Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    Write-LogRaw -Message "Log Level: $LogLevel"
    Write-LogRaw -Message $header
    
    return @{
        Success = $true
        LogFile = $script:LogFilePath
    }
}

function New-LoggerContext {
    param(
        [Parameter(Mandatory = $false)]
        [string]$Context = "Main"
    )
    
    return @{
        Context = $Context
        LogFile = $script:LogFilePath
        LogLevel = $script:CurrentLogLevel
    }
}

function Write-LogRaw {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )
    
    if ($script:LogFilePath) {
        try {
            Add-Content -Path $script:LogFilePath -Value $Message -Encoding UTF8
        } catch { }
    }
}

function Write-LogEntry {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        
        [Parameter(Mandatory = $true)]
        [ValidateSet("DEBUG", "INFO", "WARNING", "ERROR")]
        [string]$Level,
        
        [Parameter(Mandatory = $false)]
        [string]$Context = "Main"
    )
    
    $currentPriority = 1
    if ($script:LogLevelPriority.ContainsKey($script:CurrentLogLevel)) {
        $currentPriority = $script:LogLevelPriority[$script:CurrentLogLevel]
    }
    
    $messagePriority = $script:LogLevelPriority[$Level]
    
    if ($messagePriority -lt $currentPriority) {
        return
    }
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
    $formattedMessage = "[$timestamp] [$Level] [$Context] $Message"
    
    switch ($Level) {
        "DEBUG"   { Write-Host $formattedMessage -ForegroundColor Gray }
        "INFO"    { Write-Host $formattedMessage -ForegroundColor Cyan }
        "WARNING" { Write-Host $formattedMessage -ForegroundColor Yellow }
        "ERROR"   { Write-Host $formattedMessage -ForegroundColor Red }
    }
    
    Write-LogRaw -Message $formattedMessage
}

function Log-Debug {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    if ([string]::IsNullOrEmpty($Message)) { return }
    
    $context = "Main"
    if ($Logger) {
        try { $context = $Logger.Context } catch { }
    }
    
    Write-LogEntry -Message $Message -Level "DEBUG" -Context $context
}

function Log-Info {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    if ([string]::IsNullOrEmpty($Message)) { return }
    
    $context = "Main"
    if ($Logger) {
        try { $context = $Logger.Context } catch { }
    }
    
    Write-LogEntry -Message $Message -Level "INFO" -Context $context
}

function Log-Warning {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    if ([string]::IsNullOrEmpty($Message)) { return }
    
    $context = "Main"
    if ($Logger) {
        try { $context = $Logger.Context } catch { }
    }
    
    Write-LogEntry -Message $Message -Level "WARNING" -Context $context
}

function Log-Error {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    if ([string]::IsNullOrEmpty($Message)) { return }
    
    $context = "Main"
    if ($Logger) {
        try { $context = $Logger.Context } catch { }
    }
    
    Write-LogEntry -Message $Message -Level "ERROR" -Context $context
}

function Log-Separator {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Title = ""
    )
    
    $separator = "=" * 60
    if ($Title) {
        $line = "$separator $Title $separator"
        if ($line.Length -gt 60) { $line = $line.Substring(0, 60) }
        Log-Info $Logger $line
    } else {
        Log-Info $Logger $separator
    }
}

function Log-StepStart {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $true)]
        [string]$StepName,
        
        [Parameter(Mandatory = $false)]
        [string]$Description = ""
    )
    
    Log-Separator $Logger
    Log-Info $Logger "Step: $StepName"
    if ($Description) {
        Log-Info $Logger "Description: $Description"
    }
    Log-Separator $Logger
}

function Log-StepEnd {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $true)]
        [string]$StepName,
        
        [Parameter(Mandatory = $true)]
        [bool]$Success,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    $status = if ($Success) { "COMPLETED" } else { "FAILED" }
    
    Log-Info $Logger "Step ${StepName}: $status"
    if ($Message) {
        Log-Info $Logger $Message
    }
    Log-Separator $Logger
}
