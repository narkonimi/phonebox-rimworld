param(
    [switch]$Uninstall,
    [switch]$SkipApiCheck,
    [string]$RimWorldPath,
    [string]$ModsPath
)

$ErrorActionPreference = 'Continue'

$Repo = "https://raw.githubusercontent.com/narkonimi/phonebox-rimworld/main"
$Version = "v1"
$ConfigPath = Join-Path $env:APPDATA "PhoneBox\config.json"
$PhoneBoxAgent = Join-Path $env:LOCALAPPDATA "PhoneBox\app\PhoneBoxAgent.exe"
$ModsConfigPath = Join-Path $env:USERPROFILE "AppData\LocalLow\Ludeon Studios\RimWorld by Ludeon Studios\Config\ModsConfig.xml"
$ModName = "PhoneBoxHealth"
$ModPackageId = "narkonimi.phoneboxhealth"

function Write-I($m) { Write-Host "[*] $m" -ForegroundColor Cyan }
function Write-O($m) { Write-Host "[+] $m" -ForegroundColor Green }
function Write-W($m) { Write-Host "[!] $m" -ForegroundColor Yellow }
function Write-E($m) { Write-Host "[-] $m" -ForegroundColor Red }

function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1
        return @{ Code = $LASTEXITCODE; Output = ($out | Out-String) }
    } catch {
        return @{ Code = -1; Output = $_.Exception.Message }
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Find-Python {
    try {
        $py = (& py -3 -c "import sys; print(sys.executable)" 2>$null | Out-String).Trim()
        if ($py -and ($py -notmatch 'WindowsApps')) { return $py }
    } catch {}
    $searches = @(
        "$env:LOCALAPPDATA\Python\pythoncore-*\python.exe",
        "$env:ProgramFiles\Python*\python.exe",
        "${env:ProgramFiles(x86)}\Python*\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python*\python.exe"
    )
    foreach ($pat in $searches) {
        $c = Get-ChildItem $pat -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.FullName }
    }
    return $null
}

function Find-RimWorld {
    $candidates = @()
    try {
        foreach ($regKey in @("HKLM:\SOFTWARE\WOW6432Node\Valve\Steam", "HKLM:\SOFTWARE\Valve\Steam")) {
            $steamPath = (Get-ItemProperty $regKey -ErrorAction SilentlyContinue).InstallPath
            if ($steamPath) {
                $candidates += Join-Path $steamPath "steamapps\common\RimWorld"
                try {
                    $libFile = Join-Path $steamPath "steamapps\libraryfolders.vdf"
                    if (Test-Path $libFile) {
                        $content = Get-Content $libFile -Raw
                        foreach ($m in [regex]::Matches($content, '"path"\s+"([^"]+)"')) {
                            $lib = $m.Groups[1].Value -replace '\\\\', '\'
                            $candidates += Join-Path $lib "steamapps\common\RimWorld"
                        }
                    }
                } catch {}
            }
        }
    } catch {}
    $candidates += @(
        "C:\Program Files (x86)\Steam\steamapps\common\RimWorld",
        "C:\Program Files\Steam\steamapps\common\RimWorld",
        "C:\GOG Games\RimWorld"
    )
    foreach ($drive in @("C:", "D:", "E:", "F:")) {
        if (-not (Test-Path $drive)) { continue }
        try {
            $found = Get-ChildItem -Path $drive -Filter "RimWorld.exe" -Recurse -Depth 4 -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $candidates += $found.DirectoryName }
        } catch {}
    }
    foreach ($cand in $candidates) {
        if ($cand -and (Test-Path (Join-Path $cand "Assembly-CSharp.dll"))) {
            return (Resolve-Path $cand).Path
        }
    }
    return $null
}

function Test-PhoneBox {
    $r = Invoke-Native "curl.exe" @("-s", "-m", "2", "http://127.0.0.1:8765/api/version")
    return ($r.Code -eq 0 -and $r.Output -match '"version"')
}

function Test-RimApi {
    $r = Invoke-Native "curl.exe" @("-s", "-m", "3", "http://127.0.0.1:228/api/v1/version")
    return ($r.Code -eq 0 -and $r.Output -match '"success"')
}

function Uninstall-All {
    param([string]$Mods)
    Write-I "Удаление..."
    $modDir = Join-Path $Mods $ModName
    if (Test-Path $modDir) {
        Remove-Item $modDir -Recurse -Force
        Write-O "Мод удалён: $modDir"
    }
    if (Test-Path $ModsConfigPath) {
        Copy-Item $ModsConfigPath "$ModsConfigPath.bak" -Force
        try {
            $xml = [xml](Get-Content $ModsConfigPath -Raw -Encoding UTF8)
            $removed = $false
            foreach ($li in @($xml.ModsConfigData.activeMods.li)) {
                if ($li -eq $ModPackageId) {
                    [void]$li.ParentNode.RemoveChild($li)
                    $removed = $true
                }
            }
            if ($removed) {
                $xml.Save($ModsConfigPath)
                Write-O "Убрано из ModsConfig.xml"
            }
        } catch {
            Write-W "Патч ModsConfig не сработал: $($_.Exception.Message)"
        }
    }
    if (Test-Path $ConfigPath) {
        Copy-Item $ConfigPath "$ConfigPath.bak" -Force
        try {
            $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.controls -and $cfg.controls.actions) {
                $cfg.controls.actions = @($cfg.controls.actions | Where-Object { $_.id -notmatch '^rim-' })
            }
            if ($cfg.pages) {
                $cfg.pages = @($cfg.pages | Where-Object { $_.id -ne 'rimworld' })
            }
            $cfg | ConvertTo-Json -Depth 30 | Set-Content $ConfigPath -Encoding UTF8
            Write-O "Конфиг почищен"
        } catch {
            Write-W "Патч конфига не сработал: $($_.Exception.Message)"
        }
    }
    Get-CimInstance Win32_Process -Filter "Name='pythonw.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'rim_watch' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-O "Удаление завершено"
}

if ($Uninstall) {
    if (-not $RimWorldPath) { $RimWorldPath = Find-RimWorld }
    if (-not $RimWorldPath) { $RimWorldPath = Read-Host "Путь к RimWorld" }
    if (-not $ModsPath) { $ModsPath = Join-Path $RimWorldPath "Mods" }
    Uninstall-All -Mods $ModsPath
    return
}

Write-Host ""
Write-Host "=== Установщик RimWorld PhoneBox ===" -ForegroundColor Cyan
Write-Host ""

if (-not $RimWorldPath) {
    Write-I "Ищу RimWorld..."
    $RimWorldPath = Find-RimWorld
    if ($RimWorldPath) {
        Write-O "Найден: $RimWorldPath"
        $confirm = Read-Host "Использовать этот путь? (y/n, Enter = y)"
        if ($confirm -eq 'n') { $RimWorldPath = Read-Host "Путь к RimWorld" }
    } else {
        Write-W "RimWorld не найден"
        $RimWorldPath = Read-Host "Путь к RimWorld (папка с RimWorld.exe)"
    }
}

if (-not (Test-Path (Join-Path $RimWorldPath "Assembly-CSharp.dll"))) {
    Write-E "Не похоже на RimWorld: $RimWorldPath"
    exit 1
}
Write-O "RimWorld: $RimWorldPath"

if (-not $ModsPath) { $ModsPath = Join-Path $RimWorldPath "Mods" }
if (-not (Test-Path $ModsPath)) {
    New-Item -ItemType Directory -Path $ModsPath | Out-Null
    Write-O "Создана папка Mods: $ModsPath"
}

Write-I "Проверяю PhoneBox..."
$pbExists = (Test-Path $PhoneBoxAgent)
$pbRunning = Test-PhoneBox

if (-not $pbExists -and -not $pbRunning) {
    Write-W "PhoneBox не найден"
    $answer = Read-Host "Открыть страницу загрузки PhoneBox? (y/n)"
    if ($answer -eq 'y') {
        Start-Process "https://github.com/ersinkoc/phonebox/releases/latest"
        Write-W "Скачай PhoneBoxAgent.exe и установи, потом нажми Enter"
        Read-Host "Enter..."
        $pbExists = (Test-Path $PhoneBoxAgent)
        if (-not $pbExists) {
            Write-E "PhoneBox всё ещё не найден"
            exit 1
        }
    } else {
        Write-E "PhoneBox обязателен. Установи вручную."
        exit 1
    }
} else {
    Write-O "PhoneBox: OK (запущен=$pbRunning)"
}

Write-I "Проверяю Python..."
$python = Find-Python
if (-not $python) {
    Write-W "Python не найден"
    Write-I "Пробую установить через winget..."
    $wg = Invoke-Native "winget" @("install", "Python.Python.3.15", "--silent", "--accept-package-agreements", "--accept-source-agreements")
    if ($wg.Code -ne 0) {
        Write-W "winget не сработал"
        Write-E "Установи Python вручную с python.org"
        exit 1
    }
    Start-Sleep -Seconds 5
    $python = Find-Python
    if (-not $python) {
        Write-E "Python не установился. Установи вручную."
        exit 1
    }
}
Write-O "Python: $python"

$pythonw = Join-Path (Split-Path $python) "pythonw.exe"
if (-not (Test-Path $pythonw)) {
    Write-W "pythonw.exe не найден — используется python.exe"
    $pythonw = $python
}
Write-O "pythonw: $pythonw"

if (-not $SkipApiCheck) {
    if (-not (Test-RimApi)) {
        Write-W "RIMAPI не отвечает на 228 (запусти RimWorld с RIMAPI или -SkipApiCheck)"
    } else {
        Write-O "RIMAPI: OK"
    }
}

Write-I "Качаю файлы мода..."
$modDir = Join-Path $ModsPath $ModName
New-Item -ItemType Directory -Path "$modDir\About" -Force | Out-Null
New-Item -ItemType Directory -Path "$modDir\Assemblies" -Force | Out-Null
New-Item -ItemType Directory -Path "$modDir\scripts" -Force | Out-Null

$files = @{
    "About\About.xml" = "mod/About/About.xml"
    "Assemblies\PhoneBoxHealth.dll" = "mod/Assemblies/PhoneBoxHealth.dll"
    "scripts\rim_watch.py" = "mod/scripts/rim_watch.py"
    "scripts\rim_cmd.py" = "mod/scripts/rim_cmd.py"
    "scripts\widget_rimworld.html" = "mod/scripts/widget_rimworld.html"
}

foreach ($entry in $files.GetEnumerator()) {
    $url = "$Repo/$($entry.Value)?v=$Version"
    $dest = Join-Path $modDir $entry.Key
    try {
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction Stop
        $size = (Get-Item $dest).Length
        Write-O "  $($entry.Key) ($size байт)"
    } catch {
        Write-E "  Не скачалось: $($entry.Value) — $($_.Exception.Message)"
        exit 1
    }
}

Set-Content (Join-Path $modDir "scripts\pythonw_path.txt") -Value $pythonw -Encoding UTF8 -NoNewline
Write-O "pythonw_path.txt записан"

Write-I "Добавляю мод в ModsConfig.xml..."
if (Test-Path $ModsConfigPath) {
    Copy-Item $ModsConfigPath "$ModsConfigPath.bak" -Force
    try {
        $xml = [xml](Get-Content $ModsConfigPath -Raw -Encoding UTF8)
        $active = $xml.ModsConfigData.activeMods
        if (-not ($active.li -contains $ModPackageId)) {
            $newLi = $xml.CreateElement('li')
            $newLi.InnerText = $ModPackageId
            $rimapi = $active.li | Where-Object { $_ -eq 'RedEyeDev.RIMAPI' } | Select-Object -First 1
            if ($rimapi) { [void]$active.InsertAfter($newLi, $rimapi) }
            else { [void]$active.AppendChild($newLi) }
            $xml.Save($ModsConfigPath)
            Write-O "Добавлено $ModPackageId в activeMods"
        } else {
            Write-O "Уже в activeMods"
        }
    } catch {
        Write-W "Патч ModsConfig не сработал: $($_.Exception.Message)"
    }
} else {
    Write-W "ModsConfig.xml не найден — запусти RimWorld один раз и повтори установку"
}

Write-I "Патчу конфиг PhoneBox..."
if (-not (Test-Path $ConfigPath)) {
    Write-W "config.json не найден: $ConfigPath"
    Write-W "Запусти PhoneBox один раз и повтори установку"
} else {
    Copy-Item $ConfigPath "$ConfigPath.bak" -Force
    try {
        $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

        if (-not ($cfg.PSObject.Properties.Name -contains 'controls')) {
            $cfg | Add-Member -NotePropertyName 'controls' -NotePropertyValue ([PSCustomObject]@{ actions = @() }) -Force
        }
        if (-not ($cfg.controls.PSObject.Properties.Name -contains 'actions')) {
            $cfg.controls | Add-Member -NotePropertyName 'actions' -NotePropertyValue @() -Force
        }

        $kept = @($cfg.controls.actions | Where-Object { $_.id -notmatch '^rim-speed-' })

        $target = "pythonw.exe"
        $ymSeek = $cfg.controls.actions | Where-Object { $_.id -eq 'ym-seek' } | Select-Object -First 1
        if ($ymSeek -and $ymSeek.target) { $target = $ymSeek.target }

        $hasWorkPriority = $kept | Where-Object { $_.id -eq 'rim-work-priority' }
        if (-not $hasWorkPriority) {
            $kept += [PSCustomObject]@{
                id = "rim-work-priority"
                label = "RimWorkPriority"
                kind = "task"
                target = $target
                argument = "rim_cmd.py work-priority {value}"
                enabled = $true
            }
        }

        $newActions = @()
        foreach ($i in 0..3) {
            $newActions += [PSCustomObject]@{
                id = "rim-speed-$i"
                label = "RimSpeed$i"
                kind = "task"
                target = $target
                argument = "rim_cmd.py speed $i"
                enabled = $true
            }
        }

        $cfg.controls.actions = @($kept) + $newActions
        Write-O "Ярлыки: rim-work-priority + rim-speed-0..3"

        $widgetHtmlPath = Join-Path $modDir "scripts\widget_rimworld.html"
        $widgetHtml = Get-Content $widgetHtmlPath -Raw -Encoding UTF8

        $rimPage = $cfg.pages | Where-Object { $_.id -eq 'rimworld' } | Select-Object -First 1
        if (-not $rimPage) {
            $rimPage = [PSCustomObject]@{ id = 'rimworld'; name = 'RimWorld'; widgets = @() }
            $cfg.pages = @($cfg.pages) + $rimPage
            $rimPage = $cfg.pages | Where-Object { $_.id -eq 'rimworld' } | Select-Object -First 1
        }

        $newWidget = [PSCustomObject]@{
            id = 'html'
            type = 'html'
            x = 0
            y = 0
            w = 4
            h = 4
            options = [PSCustomObject]@{
                html = $widgetHtml
                transparent = $true
                swipe = $false
                spectrum = $false
            }
        }

        $rimPage.widgets = @($rimPage.widgets | Where-Object { $_.id -ne 'html' }) + $newWidget
        Write-O "Виджет на странице 'rimworld'"

        $cfg | ConvertTo-Json -Depth 30 | Set-Content $ConfigPath -Encoding UTF8
        Write-O "Конфиг сохранён"
    } catch {
        Write-E "Патч конфига не сработал: $($_.Exception.Message)"
        Copy-Item "$ConfigPath.bak" $ConfigPath -Force
        Write-W "Восстановлено из бэкапа"
    }
}

if (Test-Path $PhoneBoxAgent) {
    Write-I "Перезапускаю PhoneBox..."
    Get-Process PhoneBoxAgent -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    Start-Process $PhoneBoxAgent -WindowStyle Hidden
    Start-Sleep -Milliseconds 800
    Write-O "PhoneBox перезапущен"
}

Write-Host ""
Write-Host "=== Установка завершена ===" -ForegroundColor Green
Write-Host ""
Write-Host "Дальше:" -ForegroundColor Cyan
Write-Host "  1. Запусти RimWorld"
Write-Host "  2. Mods -> PhoneBox Health Bridge уже должен быть в активных"
Write-Host "  3. Загрузи сейв"
Write-Host "  4. PhoneBox -> RimWorld"
Write-Host ""
Write-Host "Удалить:" -ForegroundColor Cyan
Write-Host "  .\install-rim.ps1 -Uninstall"
