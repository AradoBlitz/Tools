# Техническое Задание (ТЗ) v4.0
## На разработку PowerShell Pipeline для Reverse Engineering Spring Boot приложений

---

## 1. Общие сведения

| Параметр | Значение |
|----------|----------|
| **Наименование системы** | Spring Boot Reconstructor Pipeline (SBRP) |
| **Цель** | Автоматизированная трансформация "толстого" Spring Boot JAR (Fat Jar) в полноценный **многомодульный** Gradle-проект |
| **Язык реализации** | PowerShell 5.1+ / 7+ |
| **Целевая платформа** | Windows |
| **Версия ТЗ** | 4.0 |

---

## 1.1. История версий

### v3.4 — Циклические зависимости из-за конфликта пакетов

**Решение:** Функция `Test-ModuleDefinesPackage()` — приоритизация по суффиксу.

### v3.5 — Spring XML imports не обнаруживались

**Решение:** Добавлен Этап 3.5 — сканирование Spring XML файлов.

### v3.5 — Internal JARs ошибочно помещались в libs/

**Решение:** Двойная фильтрация — статус И отсутствие в списке internal.

### v3.6 — Self-Resolution First

**Проблема:** Два модуля могут содержать классы в "чужих" пакетах.

**Решение:** Каждый модуль сначала резолвит импорты из своих пакетов локально.

### v3.7 — Упрощение архитектуры

**Изменения:**

1. **Удалено сканирование XML imports** — не требуется, все модули попадают в fatJar через app-main

2. **app-main зависит от ВСЕХ внутренних модулей** — для сборки Spring Boot fatJar

3. **Циклы — только предупреждение** — не разрываем, оставляем на ручное исправление

### v3.8 — Документирование интерфейсов

**Изменения:**

1. **Актуализированы интерфейсы функций** — точное соответствие реальным скриптам

2. **Добавлен раздел алгоритмов и паттернов** — документирование инженерных решений

### v3.9 — Нерешённые проблемы

**Изменения:**

1. **Добавлен раздел 8.4** — Нерешённые проблемы

2. **Задокументирована проблема рассогласования** — окружение разработчика vs целевой проект

### v4.0 — Class-to-Module Resolution (ТЕКУЩАЯ)

**Проблема:** Package-based Resolution не работает, когда:

1. **Два модуля содержат классы в одном пакете:**
   ```
   common-storage:       ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinterImpl
   common-configuration: ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter
   ```
   Self-Resolution ошибочно считает импорт локальным.

2. **Импорт из binary-library не резолвится:**
   ```java
   import org.javers.core.Javers;  // javers-core-5.8.12.jar в libs/
   ```
   Хотя JAR присутствует в libs/, импорт попадает в unresolved.

3. **implements/extends не анализируются:**
   ```java
   public class Impl implements SomeInterface { }
   ```
   Зависимость от модуля с SomeInterface не обнаруживается.

**Решение — Class-to-Module Resolution:**

1. **Карта ClassName → ModuleName** вместо Package → Module

2. **Анализ implements/extends** — разрешение типов через импорты

3. **Проверка binary-library по классам** — извлечение классов из JAR в libs/

---

## 2. КРИТИЧЕСКИ ВАЖНЫЕ ПРАВИЛА РЕАЛИЗАЦИИ

### 2.1. PowerShell 5.1 Compatibility

```powershell
# ПРАВИЛЬНО - всегда оборачивайте в @()
$files = @(Get-ChildItem -Path $dir)
Write-Host $files.Count
```

### 2.2. JAR File Handling

Spring Boot executable JAR имеет launcher script в начале файла. Всегда проверяйте ZIP signature.

### 2.3. Запуск .bat/.cmd файлов

```powershell
if ($command -match '\.(bat|cmd)$') {
    $actualCommand = 'cmd.exe'
    $actualArguments = "/c `"$command`" $arguments"
}
```

---

## 3. Архитектура системы

### 3.1. Структура директорий

```
SBRP_v4.0/
├── Main.ps1                    # Точка входа
├── Steps/
│   ├── Step0_Validation.ps1    # Валидация входных данных
│   ├── Step1_Discovery.ps1     # Распаковка и анализ JAR
│   ├── Step2_Classification.ps1 # Классификация библиотек
│   ├── Step3_Decompilation.ps1 # Декомпиляция
│   ├── Step4_Assembly.ps1      # Сборка Gradle проекта
│   ├── Step5_Fixer.ps1         # Исправление кода
│   └── Step6_DependencyResolver.ps1 # Разрешение зависимостей
├── Utils/
│   ├── Logger.ps1              # Логирование
│   ├── FileSystem.ps1          # Работа с файлами
│   └── Gradle.ps1              # Утилиты Gradle
├── bin/
│   └── vineflower.jar          # Декомпилятор
├── input/
├── output/
├── temp/
├── logs/
└── processed/
```

---

## 4. Функциональные требования (Шаги пайплайна)

### Step 0: Initialize
- Проверка Java, Gradle
- Создание структуры директорий

### Step 1: Discovery
- Проверка ZIP signature
- Распаковка JAR
- Парсинг MANIFEST.MF
- Создание context.json

### Step 2: Classification
- Анализ пакетов внутри каждого JAR
- Классификация: `internal` vs `binary-library`

### Step 3: Decompilation
- Декомпиляция main classes и internal libraries
- Vineflower параметры: `-Xmx4g -dgs=1 -rsy=1 -rbr=1 -lit=1 -ner=1 -nls=1 -ind="    "`

### Step 4: Assembly
- Создание Gradle структуры
- Копирование binary-library JAR в `libs/`
- Двойная фильтрация internal JAR

### Step 5: Code Fixer
- Нормализация кода
- Целевые фиксы

### Step 6: Dependency Resolution (v3.7+)
- **Self-Resolution First** — локальные импорты резолвятся внутри модуля
- **app-main зависит от ВСЕХ внутренних модулей**
- Сканирование Java imports
- Циклы — только предупреждение

---

## 5. STEP 6: DEPENDENCY RESOLVER (v4.0)

### 5.1. Концепция

```
┌─────────────────────────────────────────────────────────────────┐
│                     СТРУКТУРА ПРОЕКТА                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│    app-main (Spring Boot entry point, fatJar assembly)          │
│        │                                                         │
│        │ depends on ALL internal modules                         │
│        │                                                         │
│        ├──► common-configuration                                 │
│        ├──► common-storage                                       │
│        ├──► common-model                                         │
│        └──► ... (все internal модули)                            │
│                                                                  │
│    Internal модули:                                              │
│        └── зависимости через Class-to-Module Resolution          │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 5.2. Алгоритм v4.0 — Class-to-Module Resolution

**Ключевое отличие от v3.x:** Вместо Package-based поиска используем точное сопоставление классов.

#### Этап 1: Сбор карты ClassName → ModuleName

```powershell
$classToModule = @{}  # "full.class.Name" -> "module-name"

foreach ($module in $Context.modules) {
    $modulePath = Join-Path $outputRoot "$($module.path)\src\main\java"
    $javaFiles = @(Get-ChildItem -Path $modulePath -Filter "*.java" -Recurse)
    
    foreach ($file in $javaFiles) {
        $content = Get-Content $file.FullName -Raw
        
        # Извлечь package
        $package = ""
        if ($content -match 'package\s+([\w.]+)\s*;') {
            $package = $matches[1]
        }
        
        # Извлечь все class/interface/enum names
        $classMatches = [regex]::Matches($content, 
            '(?:(?:public|protected|private|abstract|final|static)\s+)* (class|interface|enum)\s+(\w+)', 
            'IgnoreCase,IgnorePatternWhitespace')
        
        foreach ($match in $classMatches) {
            $className = $match.Groups[2].Value
            $fullClassName = "$package.$className"
            $classToModule[$fullClassName] = $module.name
        }
    }
    
    Log-Info "  $($module.name): $(@($classToModule.Keys | Where-Object { $classToModule[$_] -eq $module.name }).Count) classes"
}
```

#### Этап 2: Сбор классов binary-library из libs/

```powershell
$binaryLibraryClasses = @{}  # "full.class.Name" -> $true

$libsDir = Join-Path $outputRoot "libs"
if (Test-Path $libsDir) {
    $jarFiles = @(Get-ChildItem -Path $libsDir -Filter "*.jar")
    
    foreach ($jarFile in $jarFiles) {
        try {
            $zipArchive = [System.IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
            
            foreach ($entry in $zipArchive.Entries) {
                if ($entry.FullName -like "*.class") {
                    # Convert path to class name: org/javers/core/Javers.class -> org.javers.core.Javers
                    $className = $entry.FullName `
                        -replace '\.class$', '' `
                        -replace '[/\\]', '.'
                    
                    # Skip inner classes (e.g., Class$Inner)
                    if ($className -notmatch '\$') {
                        $binaryLibraryClasses[$className] = $true
                    }
                }
            }
            
            $zipArchive.Dispose()
        } catch { }
    }
}

Log-Info "Collected $(@($binaryLibraryClasses.Keys).Count) classes from binary libraries"
```

#### Этап 3: Сканирование файлов с анализом imports, implements, extends

```powershell
$dependencies = @{}
$unresolvedImports = @{}

foreach ($module in $Context.modules) {
    $moduleName = $module.name
    $modulePath = Join-Path $outputRoot "$($module.path)\src\main\java"
    
    $externalDeps = @{}
    $unresolved = @{}
    $myClasses = @($classToModule.Keys | Where-Object { $classToModule[$_] -eq $moduleName })
    
    $javaFiles = @(Get-ChildItem -Path $modulePath -Filter "*.java" -Recurse)
    
    foreach ($file in $javaFiles) {
        $content = Get-Content $file.FullName -Raw
        
        # =========================================================
        # 3.1. Собираем импорты в Map: SimpleName -> FullName
        # =========================================================
        $importMap = @{}
        $importMatches = [regex]::Matches($content, '^import\s+([\w.]+)\s*;', 'Multiline')
        
        foreach ($match in $importMatches) {
            $fullName = $match.Groups[1].Value
            $simpleName = $fullName -replace '.*\.', ''  # getLastSegment
            $importMap[$simpleName] = $fullName
        }
        
        # =========================================================
        # 3.2. Анализируем imports
        # =========================================================
        foreach ($match in $importMatches) {
            $importClass = $match.Groups[1].Value
            
            # Skip standard packages
            if ($importClass -match '^(java|javax|sun|com\.sun)\.') { continue }
            
            # SELF-RESOLUTION: Мой класс?
            if ($myClasses -contains $importClass) { continue }
            
            # INTERNAL: В другом модуле?
            if ($classToModule.ContainsKey($importClass)) {
                $externalDeps[$classToModule[$importClass]] = $true
                continue
            }
            
            # BINARY-LIBRARY: В libs/?
            if ($binaryLibraryClasses.ContainsKey($importClass)) { continue }
            
            # UNRESOLVED
            $unresolved[$importClass] = $true
        }
        
        # =========================================================
        # 3.3. Анализируем extends
        # =========================================================
        if ($content -match 'class\s+(\w+)\s+extends\s+(\w+)') {
            $className = $matches[1]
            $extendsName = $matches[2]
            
            $resolvedExtends = Resolve-TypeName -TypeName $extendsName -ImportMap $importMap -Content $content
            if ($resolvedExtends) {
                if ($classToModule.ContainsKey($resolvedExtends) -and $classToModule[$resolvedExtends] -ne $moduleName) {
                    $externalDeps[$classToModule[$resolvedExtends]] = $true
                }
            }
        }
        
        # =========================================================
        # 3.4. Анализируем implements
        # =========================================================
        $implMatches = [regex]::Matches($content, 'implements\s+([^{]+?)(?:\s*\{|\s*$)', 'Multiline')
        
        foreach ($match in $implMatches) {
            $interfaces = $match.Groups[1].Value -split ','
            
            foreach ($iface in $interfaces) {
                $ifaceName = $iface.Trim()
                if ([string]::IsNullOrWhiteSpace($ifaceName)) { continue }
                
                # Remove generics
                $ifaceName = $ifaceName -replace '<.*>', ''
                
                $resolvedIface = Resolve-TypeName -TypeName $ifaceName -ImportMap $importMap -Content $content
                
                if ($resolvedIface) {
                    if ($classToModule.ContainsKey($resolvedIface) -and $classToModule[$resolvedIface] -ne $moduleName) {
                        $externalDeps[$classToModule[$resolvedIface]] = $true
                    }
                }
            }
        }
    }
    
    $dependencies[$moduleName] = @($externalDeps.Keys)
    $unresolvedImports[$moduleName] = @($unresolved.Keys)
    
    Log-Info "  $moduleName: deps=$(@($externalDeps.Keys).Count), unresolved=$(@($unresolved.Keys).Count)"
}
```

#### Этап 3.5: Функция Resolve-TypeName

```powershell
function Resolve-TypeName {
    param(
        [string]$TypeName,
        [hashtable]$ImportMap,
        [string]$Content
    )
    
    if ([string]::IsNullOrWhiteSpace($TypeName)) { return $null }
    
    # Already FQN (contains dot)
    if ($TypeName -match '\.') {
        return $TypeName
    }
    
    # Check imports
    if ($ImportMap.ContainsKey($TypeName)) {
        return $ImportMap[$TypeName]
    }
    
    # Check same-file class (inner/nested)
    if ($Content -match "class\s+$TypeName\s*[\({]") {
        # Same package - need to construct FQN
        if ($Content -match 'package\s+([\w.]+)\s*;') {
            return "$($matches[1]).$TypeName"
        }
    }
    
    # Try java.lang (auto-imported)
    $javaLangClass = "java.lang.$TypeName"
    
    return $null  # Cannot resolve
}
```

#### Этап 4: Обнаружение циклов (только предупреждение)

```powershell
foreach ($modA in $dependencies.Keys) {
    foreach ($modB in $dependencies[$modA]) {
        if ($dependencies.ContainsKey($modB) -and $dependencies[$modB] -contains $modA) {
            Log-Warning "CYCLE: $modA <-> $modB"
        }
    }
}
```

#### Этап 5: Генерация build.gradle

```powershell
# app-main зависит от ВСЕХ внутренних модулей
$allInternalModules = @($modules | Where-Object { $_.name -ne "app-main" } | ForEach-Object { $_.name })

foreach ($module in $modules) {
    if ($module.name -eq "app-main") {
        # app-main: зависит от всех internal модулей
        $moduleDeps = $allInternalModules
    } else {
        # internal: зависимости из импортов
        $moduleDeps = $dependencies[$module.name]
    }
    
    # Generate build.gradle
    New-ModuleBuildGradle -ModuleDependencies $moduleDeps -IsMainModule ($module.name -eq "app-main")
}
```

### 5.3. Пример разрешения конфликта

**Проблема:**
```
common-storage:       ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinterImpl
common-configuration: ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter
```

**v3.x (Package-based):**
```
import ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter
  → StartsWith("ru.rtlabs.smev3.adapter.common.configuration.") = TRUE
  → Считается ЛОКАЛЬНЫМ (ошибка!)
```

**v4.0 (Class-to-Module):**
```
import ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter
  → classToModule["ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter"] = "common-configuration"
  → Зависимость: common-storage → common-configuration ✓
```

---

## 6. ИНТЕРФЕЙСЫ ФУНКЦИЙ

### 6.1. Главный модуль (Main.ps1)

#### Show-Banner

```powershell
function Show-Banner
```

**Назначение:** Вывод баннера с информацией о версии пайплайна.

**Входные параметры:** Нет

**Возвращаемое значение:** Нет (вывод в консоль)

---

### 6.2. Step0_Validation.ps1

#### Invoke-Step0Validation

```powershell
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
}
```

**Назначение:** Валидация входных параметров и окружения перед запуском пайплайна.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $SourceJar | string | Да | Путь к исходному JAR файлу |
| $OutputDir | string | Нет | Директория для вывода (по умолчанию рядом с JAR) |
| $TempDir | string | Нет | Временная директория |
| $Context | hashtable | Нет | Существующий контекст (для продолжения) |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]           # Успешность выполнения
    Context = [hashtable]      # Инициализированный контекст
    Result = @{
        JavaAvailable = [bool]
        JavaVersion = [string]
        GradleAvailable = [bool]
        GradleVersion = [string]
        DirectoriesCreated = [array]
        Errors = [array]
        Warnings = [array]
    }
}
```

---

### 6.3. Step1_Discovery.ps1

#### Invoke-Step1Discovery

```powershell
function Invoke-Step1Discovery {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    );
}
```

**Назначение:** Распаковка и анализ структуры JAR файла.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    IsSpringBootApplication = [bool]
    LibrariesFound = [int]
    MainClassesFound = [int]
    Errors = [array]
    Warnings = [array]
}
```

**Изменения в Context:**
- `$Context.project.mainClass` — Main-Class из MANIFEST.MF
- `$Context.project.bootVersion` — Spring Boot версия
- `$Context.project.javaVersion` — Определённая версия Java
- `$Context.project.basePackage` — Базовый пакет
- `$Context.libraries` — Массив библиотек

**Структура элемента libraries:**
```powershell
@{
    fileName = [string]        # Имя файла JAR
    basePath = [string]        # Полный путь к файлу
    sha1 = [string]            # SHA1 хеш
    status = [string]          # "internal" | "binary-library" | "unknown"
    packages = [array]         # Список пакетов внутри JAR
    moduleName = [string]      # Имя модуля (для internal)
    mavenCoords = [string]     # Maven координаты (если найдены)
    artifactId = [string]      # Artifact ID
    version = [string]         # Версия
    sizeBytes = [long]         # Размер в байтах
}
```

---

### 6.4. Step2_Classification.ps1

#### Invoke-Step2Classification

```powershell
function Invoke-Step2Classification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
}
```

**Назначение:** Классификация библиотек как internal или binary-library.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    InternalLibraries = [int]
    BinaryLibraries = [int]
    SkippedLibraries = [int]
    Errors = [array]
    Warnings = [array]
}
```

**Алгоритм классификации:**
1. Проверка по blacklist (spring, hibernate, jackson, etc.)
2. Проверка пакетов на соответствие root pattern
3. Установка статуса и moduleName

---

### 6.5. Step3_Decompilation.ps1

#### Invoke-Step3Decompilation

```powershell
function Invoke-Step3Decompilation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context,
        
        [Parameter(Mandatory = $false)]
        [string]$DecompilerPath = ""
    )
}
```

**Назначение:** Декомпиляция internal библиотек и main classes.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |
| $DecompilerPath | string | Нет | Путь к декомпилятору Vineflower |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    TotalFilesDecompiled = [int]
    MainClassesDecompiled = [int]
    LibrariesDecompiled = [int]
    Errors = [array]
    Warnings = [array]
}
```

#### Invoke-Decompiler (внутренняя функция)

```powershell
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
}
```

**Назначение:** Запуск Vineflower декомпилятора.

**Параметры Vineflower (из TZ):**
```
-Xmx4g -dgs=1 -rsy=1 -rbr=1 -lit=1 -ner=1 -nls=1 -ind="    "
```

---

### 6.6. Step4_Assembly.ps1

#### Invoke-Step4Assembly

```powershell
function Invoke-Step4Assembly {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
}
```

**Назначение:** Сборка многомодульной Gradle структуры проекта.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    ModulesCreated = [int]
    FilesCopied = [int]
    ResourcesMoved = [int]
    Errors = [array]
    Warnings = [array]
}
```

---

### 6.7. Step5_Fixer.ps1

#### Invoke-Step5Fixer

```powershell
function Invoke-Step5Fixer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
}
```

**Назначение:** Исправление типичных проблем декомпилированного кода.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    FilesProcessed = [int]
    FilesFixed = [int]
    Errors = [array]
    Warnings = [array]
}
```

**Категории исправлений:**

**Категория 1: Схлопывание (нормализация)**
- Удаление переносов строк перед точками в цепочках вызовов

**Категория 2: Целевые фиксы**
- Velocity Exception Handling — оборачивание .init(), template.merge(), getTemplate() в try-catch
- Scheduler List Cast — вставка (List) каста
- InteractionConverter — исправление duplicate variable `statistic`
- Annotation cast — каст для getAnnotation()
- L-Value fix — исправление `7 = ...` на `Object var7 = ...`

---

### 6.8. Step6_DependencyResolver.ps1

#### Invoke-Step6DependencyResolver

```powershell
function Invoke-Step6DependencyResolver {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Context
    )
}
```

**Назначение:** Разрешение зависимостей между модулями.

**Входные параметры:**
| Параметр | Тип | Обязательный | Описание |
|----------|-----|--------------|----------|
| $Context | hashtable | Да | Контекст пайплайна |

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    ModuleDependencies = [hashtable]   # moduleName -> [dependencies]
    UnresolvedImports = [hashtable]    # moduleName -> [unresolved]
    CyclesDetected = [array]           # Массив циклов
    BuildOrder = [array]               # Топологический порядок
    Errors = [array]
    Warnings = [array]
}
```

#### New-ModuleBuildGradleV37

```powershell
function New-ModuleBuildGradleV37 {
    param(
        [array]$ModuleDependencies = @(),
        [array]$UnresolvedImports = @(),
        [bool]$IsMainModule = $false,
        [string]$SpringBootVersion = "2.7.0",
        [string]$MainClass = "",
        [string]$JavaVersion = "1.8"
    )
}
```

**Назначение:** Генерация содержимого build.gradle для модуля.

**Возвращаемое значение:** [string] — содержимое build.gradle

---

### 6.9. Utils/Logger.ps1

#### Initialize-Logger

```powershell
function Initialize-Logger {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogPath,
        
        [Parameter(Mandatory = $false)]
        [ValidateSet("DEBUG", "INFO", "WARNING", "ERROR", "NONE")]
        [string]$LogLevel = "INFO"
    )
}
```

**Назначение:** Инициализация системы логирования.

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    LogFile = [string]  # Путь к файлу лога
}
```

#### New-LoggerContext

```powershell
function New-LoggerContext {
    param(
        [Parameter(Mandatory = $false)]
        [string]$Context = "Main"
    )
}
```

**Назначение:** Создание контекста логгера для шага.

**Возвращаемое значение:**
```powershell
@{
    Context = [string]   # Имя контекста
    LogFile = [string]   # Путь к файлу лога
    LogLevel = [string]  # Уровень логирования
}
```

#### Log-Info, Log-Debug, Log-Warning, Log-Error

```powershell
function Log-Info {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
}
```

**Назначение:** Вывод сообщения соответствующего уровня.

#### Log-StepStart, Log-StepEnd

```powershell
function Log-StepStart {
    param(
        [Parameter(Mandatory = $false)]
        $Logger = $null,
        
        [Parameter(Mandatory = $true)]
        [string]$StepName,
        
        [Parameter(Mandatory = $false)]
        [string]$Description = ""
    )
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
}
```

**Назначение:** Маркировка начала и конца шага пайплайна.

---

### 6.10. Utils/FileSystem.ps1

#### Write-FileUTF8NoBOM

```powershell
function Write-FileUTF8NoBOM {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        
        [Parameter(Mandatory = $true)]
        [string]$Content,
        
        [Parameter(Mandatory = $false)]
        [switch]$Append
    )
}
```

**Назначение:** Запись файла в UTF-8 без BOM.

#### Read-FileUTF8

```powershell
function Read-FileUTF8 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
}
```

**Назначение:** Чтение файла в UTF-8.

**Возвращаемое значение:** [string] — содержимое файла

#### Expand-JarFile

```powershell
function Expand-JarFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$JarPath,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        
        [Parameter(Mandatory = $false)]
        $Logger = $null
    )
}
```

**Назначение:** Распаковка JAR файла (включая Spring Boot executable JAR).

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    OutputPath = [string]
    IsSpringBootExecutable = [bool]
    ZipOffset = [int]  # Смещение ZIP signature (для Spring Boot JAR)
}
```

#### Get-JarManifest

```powershell
function Get-JarManifest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExtractedPath
    )
}
```

**Назначение:** Парсинг MANIFEST.MF файла.

**Возвращаемое значение:** [hashtable] — пары ключ-значение из MANIFEST.MF

#### Get-FileSHA1, Get-FileSHA256

```powershell
function Get-FileSHA1 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
}
```

**Назначение:** Вычисление хеша файла.

**Возвращаемое значение:** [string] — хеш в нижнем регистре

---

### 6.11. Utils/Gradle.ps1

#### Get-SpringBootRequirements

```powershell
function Get-SpringBootRequirements {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BootVersion
    )
}
```

**Назначение:** Определение требований Java/Gradle по версии Spring Boot.

**Возвращаемое значение:**
```powershell
@{
    MinJava = [string]      # Минимальная версия Java
    MaxJava = [string]      # Максимальная версия Java
    Gradle = [string]       # Рекомендуемая версия Gradle
    DependencyManagement = [string]  # Версия dependency-management plugin
}
```

#### New-RootBuildGradle

```powershell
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
}
```

**Назначение:** Генерация корневого build.gradle.

**Возвращаемое значение:** [string] — содержимое build.gradle

#### New-SettingsGradle

```powershell
function New-SettingsGradle {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectName,
        
        [Parameter(Mandatory = $false)]
        [array]$Modules = @()
    )
}
```

**Назначение:** Генерация settings.gradle.

**Возвращаемое значение:** [string] — содержимое settings.gradle

#### New-GradleWrapper

```powershell
function New-GradleWrapper {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectPath,
        
        [Parameter(Mandatory = $false)]
        [string]$GradleVersion = "7.6.3"
    )
}
```

**Назначение:** Создание Gradle wrapper файлов.

**Возвращаемое значение:**
```powershell
@{
    Success = [bool]
    WrapperPath = [string]
}
```

#### Find-DependencyCycles

```powershell
function Find-DependencyCycles {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Dependencies
    )
}
```

**Назначение:** Обнаружение циклических зависимостей (DFS).

**Возвращаемое значение:** [array] — массив циклов

#### Get-TopologicalOrder

```powershell
function Get-TopologicalOrder {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Dependencies
    )
}
```

**Назначение:** Топологическая сортировка модулей.

**Возвращаемое значение:**
```powershell
@{
    Order = [array]      # Топологический порядок
    HasCycle = [bool]    # Наличие циклов
}
```

---

## 7. МНОГОМОДУЛЬНАЯ СТРУКТУРА GRADLE ПРОЕКТА

### 7.1. Выходная структура

```
project/
├── build.gradle              # Root (plugins management)
├── settings.gradle           # include всех модулей
├── gradle.properties
├── libs/                     # binary-library JAR
│   └── *.jar
├── app-main/                 # Spring Boot entry point
│   ├── build.gradle
│   └── src/main/
│       ├── java/
│       └── resources/
├── common-configuration/
│   ├── build.gradle
│   └── src/main/java/
├── common-storage/
│   ├── build.gradle
│   └── src/main/java/
└── [other internal modules]/
```

### 7.2. mainClass конфигурация

| Spring Boot | Синтаксис |
|-------------|-----------|
| 1.x - 2.6 | `mainClassName = '...'` |
| 2.7 | `springBoot { mainClass = '...' }` |
| 3.x | `tasks.named('bootRun') { mainClass.set('...') }` |

**ВАЖНО:** mainClass указывается ТОЛЬКО в модуле app-main.

---

## 8. ОПРЕДЕЛЕНИЕ ВЕРСИЙ JAVA И GRADLE

### 8.1. Таблица совместимости Spring Boot / Java / Gradle

| Spring Boot | Min Java | Max Java | Min Gradle | Notes              |
|-------------|----------|----------|------------|--------------------|
| 1.5.x       | 6        | 8        | 2.9        | Legacy             |
| 2.0.x       | 8        | 8        | 4.0        | Java 9+ support    |
| 2.1.x       | 8        | 11       | 4.4        |                    |
| 2.2.x       | 8        | 11       | 5.6        |                    |
| 2.3.x       | 8        | 11       | 6.3        |                    |
| 2.4.x       | 8        | 11       | 6.3        |                    |
| 2.5.x       | 8        | 11       | 6.8        |                    |
| 2.6.x       | 8        | 17       | 6.8        | Java 17 support    |
| 2.7.x       | 8        | 17       | 7.5        | LTS                |
| 3.0.x       | 17       | 17       | 7.5        | Java 17 required   |
| 3.1.x       | 17       | 20       | 7.5        |                    |
| 3.2.x       | 17       | 21       | 8.0        | Java 21 support    |
| 3.3.x       | 17       | 21       | 8.5        |                    |

### 8.2. Логика определения версии Java

```
┌─────────────────────────────────────────────────────────────────┐
│              ОПРЕДЕЛЕНИЕ ВЕРСИИ JAVA                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  1. Попытка чтения из MANIFEST.MF:                              │
│     └── Build-Jdk: 1.8.0_211 → Java 8                          │
│     └── Build-Jdk: 11.0.1 → Java 11                            │
│     └── Build-Jdk: 17.0.1 → Java 17                            │
│                                                                  │
│  2. Если MANIFEST.MF не содержит Build-Jdk:                     │
│     └── Определить Spring Boot версию из MANIFEST.MF            │
│         └── Spring-Boot-Version: 2.7.x → MaxJava = 17          │
│         └── Spring-Boot-Version: 2.2.x → MaxJava = 11          │
│         └── Spring-Boot-Version: 3.0.x → MinJava = 17          │
│                                                                  │
│  3. Если версия Java > MaxJava для Spring Boot:                 │
│     └── CAP: использовать MaxJava из таблицы совместимости      │
│                                                                  │
│  4. Fallback (если ничего не определено):                       │
│     └── Java 1.8, Gradle 7.6.3                                 │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 8.3. CAP (Capability) механизм

**Проблема:** Build-Jdk может содержать версию Java, которая превышает MaxJava для данной версии Spring Boot. Например, JAR собранный Java 25, но Spring Boot 2.7.x поддерживает максимум Java 17.

**Решение:** Если версия из Build-Jdk > MaxJava — использовать MaxJava.

```powershell
# В Step1_Discovery.ps1
if ([int]$javaMajor -gt [int]$maxJavaMajor) {
    Log-Warning "Build-Jdk $buildJdk exceeds MaxJava $maxJava for Spring Boot - using $maxJava"
    $javaVersion = $maxJava
}
```

### 8.4. Нерешённые проблемы

#### 8.4.1. Рассогласование окружения сборки и целевого проекта

**Проблема:** Окружение разработчика (Java, Gradle) может значительно отличаться от требований реконструируемого проекта.

**Пример из практики:**

| Параметр | Fat JAR (исходный проект) | Рабочее окружение |
|----------|---------------------------|-------------------|
| Java | 1.8 | 25 |
| Gradle | ? (проект использует Maven) | 9.1.0 |
| Spring Boot | 2.x (предположительно) | — |
| Base Package | ru.rtlabs.smev3 | — |
| Main Class | ru.rtlabs.smev3.adapterNg.adapter.WebApplication | — |
| Libraries | 257 JAR | — |
| Size | 117.41 MB | — |

**Лог Step0 (окружение):**
```
[2026-02-27 17:03:07.612] [INFO] [Step0] Validation Summary:
[2026-02-27 17:03:07.615] [INFO] [Step0]   Source JAR:    117.41 MB
[2026-02-27 17:03:07.618] [INFO] [Step0]   Java:          25
[2026-02-27 17:03:07.624] [INFO] [Step0]   Gradle:        9.1.0
```

**Лог Step1 (извлечённые данные):**
```
[2026-02-27 17:26:12.261] [INFO] [Step1] Discovery Summary:
[2026-02-27 17:26:12.264] [INFO] [Step1]   Spring Boot:     True
[2026-02-27 17:26:12.266] [INFO] [Step1]   Base Package:    ru.rtlabs.smev3
[2026-02-27 17:26:12.269] [INFO] [Step1]   Main Class:      ru.rtlabs.smev3.adapterNg.adapter.WebApplication
[2026-02-27 17:26:12.271] [INFO] [Step1]   Java Version:    1.8
[2026-02-27 17:26:12.273] [INFO] [Step1]   Libraries:       257
```

**Конфликт:**
- Проект собран на Java 1.8 → требует sourceCompatibility = '1.8'
- Окружение имеет Java 25 и Gradle 9.1.0
- Gradle 9.x требует минимум Java 17

**Текущее решение (CAP):**
Пайплайн использует CAP механизм для Java версии проекта, но не учитывает версию Gradle в окружении.

**Возможные подходы:**

1. **Два набора версий:**
   - `project.javaVersion` — для генерируемого build.gradle (из MANIFEST.MF с CAP)
   - `environment.javaVersion` — для запуска декомпилятора и Gradle wrapper

2. **Предупреждение о несовместимости:**
   ```powershell
   if ($envGradleVersion -gt $maxGradleForProject) {
       Log-Warning "Environment Gradle $envGradleVersion may not work with project (max recommended: $maxGradleForProject)"
       Log-Warning "Consider using Gradle wrapper with specific version"
   }
   ```

3. **Автоматическая генерация wrapper с нужной версией:**
   - Определять требуемую версию Gradle по Spring Boot
   - Генерировать wrapper именно с этой версией
   - IntelliJ IDEA будет использовать wrapper, а не системный Gradle

**Статус:** Требует обсуждения и решения.

---

## 9. АЛГОРИТМЫ И ПАТТЕРНЫ ПРОЕКТИРОВАНИЯ

### 9.1. Class-to-Module Resolution (v4.0)

**Проблема:** Package-based Resolution не работает, когда:

1. **Два модуля содержат классы в одном пакете:**
   ```
   common-storage:       ru.rtlabs.smev3.adapter.common.configuration (Impl)
   common-configuration: ru.rtlabs.smev3.adapter.common.configuration (Interface)
   ```
   Self-Resolution v3.x ошибочно считает импорт интерфейса локальным.

2. **Нужно точное сопоставление** — импорт конкретного класса должен находить именно тот модуль, где этот класс определён.

**Решение — Class-to-Module Map:**

```powershell
# Вместо: Module → [packages]
# Используем: ClassName → ModuleName

$classToModule = @{}  # "com.example.MyClass" -> "module-name"

# Сбор карты
foreach ($file in $javaFiles) {
    # Извлечь package
    $content = Get-Content $file.FullName -Raw
    if ($content -match 'package\s+([\w.]+)\s*;') {
        $package = $matches[1]
    }
    
    # Извлечь class/interface/enum names
    $classMatches = [regex]::Matches($content, 
        '(?:(?:public|protected|private|abstract|final|static)\s+)* (class|interface|enum)\s+(\w+)', 
        'IgnoreCase,IgnorePatternWhitespace')
    
    foreach ($match in $classMatches) {
        $fullClassName = "$package.$($match.Groups[2].Value)"
        $classToModule[$fullClassName] = $moduleName
    }
}

# Поиск зависимости
$importClass = "ru.rtlabs.smev3.adapter.common.configuration.ConfigurationChangesPrettyPrinter"
if ($classToModule.ContainsKey($importClass)) {
    $depModule = $classToModule[$importClass]  # "common-configuration"
}
```

**Преимущества:**
- Точное сопоставление — никаких ложных срабатываний
- Работает при любом распределении классов по пакетам
- Позволяет анализировать implements/extends

---

### 9.2. Implements/Extends Analysis

**Проблема:** Зависимости через implements/extends не видны в imports:

```java
// Нет import - класс в том же пакете
package ru.rtlabs.smev3.adapter.common.configuration;

public class ConfigurationChangesPrettyPrinterImpl 
    implements ConfigurationChangesPrettyPrinter {  // Интерфейс в ДРУГОМ модуле!
}
```

**Алгоритм:**

```powershell
# 1. Собрать importMap: SimpleName -> FullName
$importMap = @{}
foreach ($match in [regex]::Matches($content, '^import\s+([\w.]+)\s*;', 'Multiline')) {
    $fullName = $match.Groups[1].Value
    $simpleName = $fullName -replace '.*\.', ''
    $importMap[$simpleName] = $fullName
}

# 2. Найти implements
if ($content -match 'implements\s+([^{]+)\s*\{') {
    $interfaces = $matches[1] -split ','
    foreach ($iface in $interfaces) {
        $ifaceName = $iface.Trim() -replace '<.*>', ''
        
        # Разрешить simple name через importMap или текущий пакет
        if ($ifaceName -notmatch '\.') {
            # Simple name - ищем в импортах
            if ($importMap.ContainsKey($ifaceName)) {
                $ifaceName = $importMap[$ifaceName]
            } else {
                # Тот же пакет
                $ifaceName = "$currentPackage.$ifaceName"
            }
        }
        
        # Найти модуль
        if ($classToModule.ContainsKey($ifaceName)) {
            $externalDeps[$classToModule[$ifaceName]] = $true
        }
    }
}
```

---

### 9.3. Binary-Library Classes Extraction

**Проблема:** Импорты из binary-library JAR попадают в unresolved.

**Решение:** Извлечь все классы из JAR в libs/:

```powershell
$binaryLibraryClasses = @{}

foreach ($jarFile in Get-ChildItem -Path "libs/" -Filter "*.jar") {
    $zipArchive = [System.IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
    
    foreach ($entry in $zipArchive.Entries) {
        if ($entry.FullName -like "*.class") {
            # org/javers/core/Javers.class -> org.javers.core.Javers
            $className = $entry.FullName `
                -replace '\.class$', '' `
                -replace '[/\\]', '.'
            
            # Skip inner classes
            if ($className -notmatch '\$') {
                $binaryLibraryClasses[$className] = $true
            }
        }
    }
    
    $zipArchive.Dispose()
}

# При сканировании импорта
if ($binaryLibraryClasses.ContainsKey($importClass)) {
    # Это binary-library - не unresolved
    continue
}
```

---

### 9.4. Pattern: Pipeline (Конвейер)

**Описание:** Пайплайн реализован как последовательность шагов, каждый из которых принимает контекст и возвращает результат.

**Структура:**
```
Step0 → Step1 → Step2 → Step3 → Step4 → Step5 → Step6
  │        │        │        │        │        │        │
  └────────┴────────┴────────┴────────┴────────┴────────┘
                         │
                    Context (hashtable)
```

**Преимущества:**
- Каждый шаг независим и тестируем
- Возможность пропуска шагов (SkipSteps)
- Возможность продолжения с любого шага (ContinueFromContext)
- Чёткая структура логов

---

### 9.3. Pattern: Context Object

**Описание:** Единый объект Context передаётся между всеми шагами и накапливает информацию о проекте.

**Структура Context:**
```powershell
@{
    meta = @{
        pipelineVersion = "2.3"
        createdAt = "2024-01-15T10:30:00"
        status = "InProgress"
        currentStep = 3
    }
    project = @{
        name = "my-application"
        version = "0.0.1-SNAPSHOT"
        basePackage = "com.example"
        mainClass = "com.example.Application"
        bootVersion = "2.7.0"
        javaVersion = "17"
    }
    paths = @{
        sourceJar = "C:\input\app.jar"
        tempRoot = "C:\temp\app_20240115_103000"
        extractedPath = "C:\temp\app_20240115_103000\extracted"
        decompiledRoot = "C:\temp\app_20240115_103000\decompiled"
        outputRoot = "C:\output\my-application"
    }
    libraries = @(...)      # Массив библиотек
    modules = @(...)        # Массив модулей
    build = @{
        gradleVersion = "7.6.3"
        dependencyManagementVersion = "1.1.4"
        springBootVersion = "2.7.0"
    }
    errors = @()
    warnings = @()
}
```

**Преимущества:**
- Централизованное хранение состояния
- Возможность сериализации в JSON
- Передача между шагами без глобальных переменных

---

### 9.4. Pattern: Strategy (Стратегия)

**Описание:** Разные стратегии генерации mainClass в зависимости от версии Spring Boot.

**Реализация (в New-ModuleBuildGradleV37):**
```powershell
if ($SpringBootVersion -match '^3\.') {
    # Стратегия для Spring Boot 3.x
    [void]$sb.AppendLine("tasks.named('bootRun') { mainClass.set('$MainClass') }")
} elseif ($SpringBootVersion -match '^2\.7') {
    # Стратегия для Spring Boot 2.7
    [void]$sb.AppendLine("springBoot { mainClass = '$MainClass' }")
} else {
    # Стратегия для Spring Boot 2.0-2.6 и 1.x
    [void]$sb.AppendLine("mainClassName = '$MainClass'")
}
```

---

### 9.5. Algorithm: ZIP Signature Detection

**Проблема:** Spring Boot executable JAR содержит launcher script перед ZIP данными, поэтому стандартные методы распаковки не работают.

**Алгоритм:**
```powershell
# Читаем первые байты файла
$jarBytes = [System.IO.File]::ReadAllBytes($JarPath)

# Проверяем ZIP signature (PK header: 0x50 0x4B)
$isStandardZip = ($jarBytes[0] -eq 0x50 -and $jarBytes[1] -eq 0x4B)

if ($isStandardZip) {
    # Стандартный JAR - распаковываем напрямую
    Expand-Archive -Path $JarPath -DestinationPath $OutputPath
} else {
    # Spring Boot executable JAR - ищем embedded ZIP
    for ($i = 0; $i -lt $searchLimit; $i++) {
        if ($jarBytes[$i] -eq 0x50 -and $jarBytes[$i+1] -eq 0x4B) {
            $zipOffset = $i
            break
        }
    }
    
    # Извлекаем embedded ZIP
    $zipBytes = New-Object byte[] ($jarBytes.Length - $zipOffset)
    [Array]::Copy($jarBytes, $zipOffset, $zipBytes, 0, $zipBytes.Length)
    # ... распаковка
}
```

---

### 9.6. Algorithm: Cycle Detection (DFS)

**Описание:** Обнаружение циклических зависимостей с помощью Depth-First Search.

**Алгоритм:**
```powershell
# Состояния: 0 = не посещён, 1 = в процессе, 2 = завершён
$visited = @{}  # node -> state
$cycles = @()

foreach ($node in $graph.Keys) {
    if ($visited[$node] -eq 0) {
        DFS-Visit -Node $node -Path @($node)
    }
}

function DFS-Visit {
    param($node, $path)
    
    $visited[$node] = 1  # В процессе
    
    foreach ($neighbor in $graph[$node]) {
        if ($visited[$neighbor] -eq 1) {
            # Нашли цикл!
            $cycles += Extract-Cycle -Path $path -From $neighbor
        } elseif ($visited[$neighbor] -eq 0) {
            DFS-Visit -Node $neighbor -Path ($path + $neighbor)
        }
    }
    
    $visited[$node] = 2  # Завершён
}
```

**Сложность:** O(V + E), где V — количество модулей, E — количество зависимостей.

---

### 9.7. Algorithm: Topological Sort (Kahn's Algorithm)

**Описание:** Определение порядка сборки модулей.

**Алгоритм:**
```powershell
# Вычисляем in-degree для каждого узла
$inDegree = @{}
foreach ($node in $graph.Keys) {
    foreach ($dep in $graph[$node]) {
        $inDegree[$dep]++
    }
}

# Добавляем узлы с in-degree = 0 в очередь
$queue = @($nodes | Where-Object { $inDegree[$_] -eq 0 })
$result = @()

while ($queue.Count -gt 0) {
    $node = $queue[0]
    $queue = $queue[1..($queue.Count-1)]
    $result += $node
    
    foreach ($dep in $graph[$node]) {
        $inDegree[$dep]--
        if ($inDegree[$dep] -eq 0) {
            $queue += $dep
        }
    }
}

# Если result.Count < nodes.Count, есть цикл
$hasCycle = ($result.Count -lt $nodes.Count)
```

**Сложность:** O(V + E)

---

### 9.8. Pattern: Fast Package Extraction

**Проблема:** Извлечение пакетов из JAR файлов путём распаковки занимает слишком много времени для сотен библиотек.

**Решение:** Использовать ZipFile.OpenRead для чтения без распаковки.

**Алгоритм:**
```powershell
$zipArchive = [System.IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
$packages = @{}

foreach ($entry in $zipArchive.Entries) {
    # Только .class файлы
    if ($entry.FullName -like "*.class") {
        $dirPath = Split-Path -Parent $entry.FullName
        if ($dirPath) {
            $packageName = $dirPath.Replace('\', '.').Replace('/', '.')
            $packages[$packageName] = $true
        }
    }
}

$zipArchive.Dispose()
```

**Преимущества:**
- Нет распаковки на диск
- В 10-50 раз быстрее для больших JAR
- Минимальное использование памяти

---

### 9.9. Pattern: Blacklist Filtering

**Описание:** Фильтрация заведомо внешних библиотек по blacklist.

**Список blacklist:**
```powershell
$blacklist = @(
    "transport",    # Netty, etc.
    "aspectj",      # AspectJ
    "crypto",       # Bouncy Castle
    "security",     # Spring Security
    "hikari",       # HikariCP
    "spring",       # Spring Framework
    "hibernate",    # Hibernate
    "jackson",      # Jackson
    "slf4j",        # SLF4J
    "log4j",        # Log4j
    "commons",      # Apache Commons
    "apache"        # Apache
)
```

**Применение:**
```powershell
foreach ($library in $libraries) {
    $isBlacklisted = $false
    foreach ($black in $blacklist) {
        if ($library.fileName -match $black) {
            $isBlacklisted = $true
            break
        }
    }
    
    if ($isBlacklisted) {
        $library.status = "binary-library"
    } else {
        # Дополнительная проверка по пакетам
        Check-Packages($library)
    }
}
```

---

### 9.10. Pattern: GString Interpolation in Gradle

**Проблема:** В Gradle `${var}` интерполируется только в двойных кавычках, в одинарных — это literal string.

**Неверно:**
```groovy
implementation fileTree(dir: '${project.rootDir}/libs', include: ['*.jar'])
// НЕ работает - ${project.rootDir} не интерполируется
```

**Верно:**
```groovy
implementation fileTree(dir: "${project.rootDir}/libs", include: ['*.jar'])
// Работает - двойные кавычки для GString
```

**В PowerShell:**
```powershell
# Неправильно (генерирует одинарные кавычки)
[void]$sb.AppendLine("    implementation fileTree(dir: '${project.rootDir}/libs', include: ['*.jar'])")

# Правильно (генерирует двойные кавычки)
[void]$sb.AppendLine("    implementation fileTree(dir: `"`${project.rootDir}/libs`", include: ['*.jar'])")
```

---

## 10. ИНЖЕНЕРНЫЕ ПРАКТИКИ

### 10.1. PowerShell 5.1 Compatibility

**Проблема:** PowerShell 5.1 возвращает скаляр вместо массива при одном элементе.

**Решение:** Всегда оборачивать в `@()`:
```powershell
# НЕПРАВИЛЬНО
$files = Get-ChildItem -Path $dir
Write-Host $files.Count  # Может быть $null!

# ПРАВИЛЬНО
$files = @(Get-ChildItem -Path $dir)
Write-Host $files.Count  # Всегда число
```

### 10.2. UTF-8 without BOM

**Проблема:** PowerShell по умолчанию пишет UTF-8 с BOM, что ломает Java компиляцию.

**Решение:**
```powershell
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($filePath, $content, $utf8NoBom)
```

### 10.3. Error Handling Pattern

```powershell
try {
    $result = Invoke-SomeOperation
    if (-not $result.Success) {
        Log-Error $logger "Operation failed: $($result.Error)"
        $context.errors += $result.Error
        return $result
    }
} catch {
    Log-Error $logger "Exception: $($_.Exception.Message)"
    Log-Error $logger $_.ScriptStackTrace
    return @{
        Success = $false
        Errors = @($_.Exception.Message)
    }
}
```

### 10.4. Progress Logging for Long Operations

```powershell
$processedCount = 0
$totalCount = @($items).Count

foreach ($item in $items) {
    $processedCount++
    
    # Progress every 100 files
    if ($processedCount % 100 -eq 0) {
        Log-Info $logger "  Progress: $processedCount / $totalCount"
    }
    
    # Process item...
}
```

---

## 11. ИЗВЕСТНЫЕ ОГРАНИЧЕНИЯ

### 11.1. Ресурсы в classpath

Если класс ищет ресурс через `Resources.getResource()`, он может не найти его при запуске через `bootRun`.

**Решения:**
1. Проверить классификацию JAR
2. Извлечь ресурсы вручную

### 11.2. Реальные циклические зависимости

Если после Self-Resolution остаются циклы — это **реальные архитектурные проблемы**.

**Решения:**
1. Объединить модули
2. Выделить общий код
3. Использовать интерфейсы

### 11.3. Декомпилятор не идеален

Vineflower может генерировать некорректный код для:
- Lambda выражений
- Generic типов
- Вложенных классов

**Решения:**
1. Code Fixer (Step5) для типичных проблем
2. Ручное исправление
3. Использование других декомпиляторов

---

## 12. ФАЙЛЫ ПРОЕКТА

| Файл | Версия | Описание |
|------|--------|----------|
| `Main.ps1` | v2.3 | Точка входа |
| `Steps/Step0_Validation.ps1` | v2.3 | Валидация |
| `Steps/Step1_Discovery.ps1` | v2.3 | Распаковка и анализ |
| `Steps/Step2_Classification.ps1` | v2.3 | Классификация библиотек |
| `Steps/Step3_Decompilation.ps1` | v2.4 | Декомпиляция |
| `Steps/Step4_Assembly.ps1` | v2.3 | Сборка проекта |
| `Steps/Step5_Fixer.ps1` | v2.5 | Исправление кода |
| `Steps/Step6_DependencyResolver.ps1` | v4.0 | Class-to-Module Resolution |
| `Utils/Logger.ps1` | v2.3 | Логирование |
| `Utils/FileSystem.ps1` | v2.3 | Работа с файлами |
| `Utils/Gradle.ps1` | v2.3 | Утилиты Gradle |
| `TZ_v4.0.md` | v4.0 | Данный документ |
