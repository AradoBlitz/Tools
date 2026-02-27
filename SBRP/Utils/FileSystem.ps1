# ==============================================================================
# FileSystem.ps1 - File system utilities for SBRP Pipeline
# Version: 2.3
# Compatible: PowerShell 5.1+
# ==============================================================================

function Get-SafeProperty {
    param(
        [Parameter(Mandatory = $false)]
        [object]$Object,
        
        [Parameter(Mandatory = $true)]
        [string]$PropertyName,
        
        [Parameter(Mandatory = $false)]
        $DefaultValue = $null
    )
    
    if ($null -eq $Object) {
        return $DefaultValue
    }
    
    try {
        if ($Object -is [hashtable]) {
            if ($Object.ContainsKey($PropertyName)) {
                return $Object[$PropertyName]
            }
        }
    } catch { }
    
    try {
        $value = $Object.$PropertyName
        if ($null -ne $value) {
            return $value
        }
    } catch { }
    
    try {
        if ($Object -is [System.Collections.IDictionary]) {
            if ($Object.Contains($PropertyName)) {
                return $Object[$PropertyName]
            }
        }
    } catch { }
    
    return $DefaultValue
}

function Test-PropertyExists {
    param(
        [Parameter(Mandatory = $false)]
        [object]$Object,
        
        [Parameter(Mandatory = $true)]
        [string]$PropertyName
    )
    
    if ($null -eq $Object) {
        return $false
    }
    
    try {
        if ($Object -is [hashtable]) {
            return $Object.ContainsKey($PropertyName)
        }
    } catch { }
    
    try {
        $value = $Object.$PropertyName
        return $true
    } catch {
        return $false
    }
}

function Write-FileUTF8NoBOM {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        
        [Parameter(Mandatory = $true)]
        [string]$Content,
        
        [Parameter(Mandatory = $false)]
        [switch]$Append
    )
    
    $directory = Split-Path -Parent $FilePath
    if ($directory -and -not (Test-Path $directory)) {
        New-Item -Path $directory -ItemType Directory -Force | Out-Null
    }
    
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    
    try {
        if ($Append) {
            # Use [System.IO.File]::Open for better PS 5.1 compatibility
            $fs = [System.IO.File]::Open($FilePath, 'Append', 'Write')
        } else {
            $fs = [System.IO.File]::Open($FilePath, 'Create', 'Write')
        }
        $sw = New-Object System.IO.StreamWriter($fs, $utf8NoBom)
        $sw.Write($Content)
        $sw.Close()
        $fs.Close()
    } catch {
        throw "Failed to write file '$FilePath': $($_.Exception.Message)"
    }
}

function Read-FileUTF8 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    
    if (-not (Test-Path $FilePath)) {
        return $null
    }
    
    try {
        $content = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
        return $content
    } catch {
        throw "Failed to read file '$FilePath': $($_.Exception.Message)"
    }
}

function New-Directory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $false)]
        [switch]$Force
    )
    
    if (Test-Path $Path) {
        if ($Force) {
            Remove-Item -Path $Path -Recurse -Force
        } else {
            return $Path
        }
    }
    
    New-Item -Path $Path -ItemType Directory -Force | Out-Null
    return $Path
}

function Copy-DirectoryRecursive {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,
        
        [Parameter(Mandatory = $true)]
        [string]$DestinationPath,
        
        [Parameter(Mandatory = $false)]
        [switch]$Force
    )
    
    if (-not (Test-Path $SourcePath)) {
        throw "Source path does not exist: $SourcePath"
    }
    
    if (Test-Path $DestinationPath) {
        if ($Force) {
            Remove-Item -Path $DestinationPath -Recurse -Force
        } else {
            throw "Destination path already exists: $DestinationPath"
        }
    }
    
    New-Item -Path $DestinationPath -ItemType Directory -Force | Out-Null
    
    $items = @(Get-ChildItem -Path $SourcePath -Force)
    foreach ($item in $items) {
        $destItem = Join-Path $DestinationPath $item.Name
        if ($item.PSIsContainer) {
            Copy-DirectoryRecursive -SourcePath $item.FullName -DestinationPath $destItem -Force
        } else {
            Copy-Item -Path $item.FullName -Destination $destItem -Force
        }
    }
}

function Remove-DirectorySafe {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    
    if (-not (Test-Path $Path)) {
        return
    }
    
    try {
        Remove-Item -Path $Path -Recurse -Force -ErrorAction Stop
    } catch {
        try {
            $emptyDir = Join-Path $env:TEMP "empty_temp_dir_$(Get-Random)"
            New-Item -Path $emptyDir -ItemType Directory -Force | Out-Null
            
            $robocopyArgs = @("`"$emptyDir`"", "`"$Path`"", "/MIR", "/R:0", "/W:0")
            Start-Process -FilePath "robocopy.exe" -ArgumentList $robocopyArgs -Wait -NoNewWindow
            
            Remove-Item -Path $emptyDir -Force
            Remove-Item -Path $Path -Force
        } catch { }
    }
}

function Expand-JarFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$JarPath,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        
        [Parameter(Mandatory = $false)]
        $Logger = $null
    )
    
    if (-not (Test-Path $JarPath)) {
        throw "JAR file not found: $JarPath"
    }
    
    if (Test-Path $OutputPath) {
        Remove-Item -Path $OutputPath -Recurse -Force
    }
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
    
    # IMPORTANT: PowerShell 5.1 Expand-Archive only recognizes .zip extension
    # Always copy JAR to temp .zip file for extraction
    $tempZip = Join-Path $env:TEMP "jar_extract_$([Guid]::NewGuid().ToString()).zip"
    
    try {
        # Read JAR file bytes
        $jarBytes = [System.IO.File]::ReadAllBytes($JarPath)
        
        # Check for ZIP signature (PK header)
        $isStandardZip = ($jarBytes[0] -eq 0x50 -and $jarBytes[1] -eq 0x4B)
        
        if ($isStandardZip) {
            # Standard ZIP/JAR - copy to temp .zip and extract
            Copy-Item -Path $JarPath -Destination $tempZip -Force
            
            try {
                Expand-Archive -Path $tempZip -DestinationPath $OutputPath -Force
            } catch {
                # Fallback: try using jar command if available
                $jarExe = Get-Command "jar" -ErrorAction SilentlyContinue
                if ($jarExe) {
                    $result = Start-Process -FilePath "jar" -ArgumentList "xf `"$JarPath`"" -WorkingDirectory $OutputPath -Wait -PassThru -NoNewWindow
                    if ($result.ExitCode -ne 0) {
                        throw "Failed to extract JAR file: $JarPath (exit code: $($result.ExitCode))"
                    }
                } else {
                    throw "Failed to extract JAR file: $JarPath - $($_.Exception.Message)"
                }
            }
            
            return @{
                Success = $true
                OutputPath = $OutputPath
                IsSpringBootExecutable = $false
            }
        }
        
        # Spring Boot executable JAR - find embedded ZIP
        $zipOffset = -1
        $searchLimit = [Math]::Min($jarBytes.Length, 100000)
        
        for ($i = 0; $i -lt $searchLimit - 3; $i++) {
            if ($jarBytes[$i] -eq 0x50 -and $jarBytes[$i+1] -eq 0x4B) {
                $zipOffset = $i
                break
            }
        }
        
        if ($zipOffset -gt 0) {
            # Extract embedded ZIP
            $zipLength = $jarBytes.Length - $zipOffset
            $zipBytes = New-Object byte[] $zipLength
            [Array]::Copy($jarBytes, $zipOffset, $zipBytes, 0, $zipLength)
            
            [System.IO.File]::WriteAllBytes($tempZip, $zipBytes)
            Expand-Archive -Path $tempZip -DestinationPath $OutputPath -Force
            
            return @{
                Success = $true
                OutputPath = $OutputPath
                IsSpringBootExecutable = $true
                ZipOffset = $zipOffset
            }
        }
        
        throw "Could not find ZIP signature in JAR file. Not a valid JAR/ZIP file: $JarPath"
        
    } finally {
        # Cleanup temp .zip file
        if (Test-Path $tempZip) {
            Remove-Item $tempZip -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-JarManifest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExtractedPath
    )
    
    $manifestPath = Join-Path $ExtractedPath "META-INF\MANIFEST.MF"
    
    if (-not (Test-Path $manifestPath)) {
        $manifestPath = Join-Path $ExtractedPath "BOOT-INF\classes\META-INF\MANIFEST.MF"
    }
    
    if (-not (Test-Path $manifestPath)) {
        return @{}
    }
    
    $manifest = @{}
    $content = Read-FileUTF8 -FilePath $manifestPath
    
    $lines = $content -split "`n"
    $currentKey = ""
    $currentValue = ""
    
    foreach ($line in $lines) {
        if ($line -match '^(\S+):\s*(.*)$') {
            if ($currentKey) {
                $manifest[$currentKey] = $currentValue.Trim()
            }
            $currentKey = $matches[1]
            $currentValue = $matches[2]
        } elseif ($line -match '^\s+(.+)$') {
            $currentValue += $matches[1]
        }
    }
    
    if ($currentKey) {
        $manifest[$currentKey] = $currentValue.Trim()
    }
    
    return $manifest
}

function Get-FileSHA1 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    
    if (-not (Test-Path $FilePath)) {
        return $null
    }
    
    try {
        $sha1 = [System.Security.Cryptography.SHA1]::Create()
        $bytes = [System.IO.File]::ReadAllBytes($FilePath)
        $hash = $sha1.ComputeHash($bytes)
        return [BitConverter]::ToString($hash).Replace("-", "").ToLower()
    } catch {
        return $null
    }
}

function Get-FileSHA256 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    
    if (-not (Test-Path $FilePath)) {
        return $null
    }
    
    try {
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        $bytes = [System.IO.File]::ReadAllBytes($FilePath)
        $hash = $sha256.ComputeHash($bytes)
        return [BitConverter]::ToString($hash).Replace("-", "").ToLower()
    } catch {
        return $null
    }
}

function Get-JavaFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $false)]
        [switch]$Recurse = $true
    )
    
    if ($Recurse) {
        return @(Get-ChildItem -Path $Path -Filter "*.java" -Recurse)
    } else {
        return @(Get-ChildItem -Path $Path -Filter "*.java")
    }
}

function Get-ResourceFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $false)]
        [array]$Extensions = @(".xml", ".properties", ".yml", ".yaml", ".json")
    )
    
    $result = @()
    
    $files = @(Get-ChildItem -Path $Path -Recurse)
    
    foreach ($file in $files) {
        if (-not $file.PSIsContainer) {
            $ext = $file.Extension.ToLower()
            if ($Extensions -contains $ext) {
                $result += $file
            }
        }
    }
    
    return $result
}
