# Tools

Набор скриптов для работы с архивами и восстановления Gradle-проектов из JAR.

## Скрипты

### extract-run.ps1
Извлечение файлов из Makeself `.run` архивов (Linux installers).

```powershell
# Извлечь все .run из папки input/
.\scripts\extract-run.ps1

# Извлечь конкретный файл
.\scripts\extract-run.ps1 -RunFile "installer.run"

# Очистить output перед извлечением
.\scripts\extract-run.ps1 -CleanBefore
```

Параметры:
- `-SourceDir` — папка с исходными файлами (по умолчанию: `input/`)
- `-OutputDir` — папка для результатов (по умолчанию: `output/`)
- `-RunFile` — конкретный файл для извлечения
- `-CleanBefore` — очистить output перед извлечением

### SBRP (Spring Boot Reconstructor Pipeline)

Восстановление многомодульного Gradle-проекта из Spring Boot JAR.

```powershell
.\SBRP\Main.ps1 -SourceJar "application.jar"
.\SBRP\Main.ps1 -SourceJar "app.jar" -OutputDir ".\output" -LogLevel DEBUG
```

Параметры:
- `-SourceJar` — путь к JAR файлу (обязательно)
- `-OutputDir` — папка для результатов
- `-TempDir` — временная папка
- `-LogLevel` — уровень логирования: DEBUG, INFO, WARNING, ERROR
- `-SkipSteps` — пропустить шаги (например: `@(5,6)`)

## Структура проекта

```
Tools/
├── scripts/              # Скрипты
│   └── extract-run.ps1
├── SBRP/                 # Pipeline восстановления
│   ├── Main.ps1          # Точка входа
│   ├── Steps/            # Шаги (0-6)
│   ├── Utils/            # Утилиты
│   └── Templates/        # Шаблоны Gradle
├── build/                # Инструменты сборки (в разработке)
└── deploy/               # Скрипты деплоя (в разработке)

data/                     # Рабочие папки (в .gitignore)
├── input/                # Входные файлы
├── output/               # Результаты
└── temp/                 # Временные файлы
```

## Требования

- PowerShell 5.1+
- WSL (для извлечения .run файлов)
- JDK 8+ (для SBRP)
- 7-Zip (опционально, для архивов)

## Лицензия

MIT
