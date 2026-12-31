param(
    [string]$GodotPath = ""
)

if ([string]::IsNullOrWhiteSpace($GodotPath)) {
    $command = Get-Command godot -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        $GodotPath = $command.Source
    }
}

if ([string]::IsNullOrWhiteSpace($GodotPath)) {
    $candidates = @(
        "F:/Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64_console.exe",
        "C:/Users/A/Documents/Godot_v4.8-stable_win64_console.exe",
        "C:/Users/A/Documents/Godot_v4.8-stable_win64.exe"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            $GodotPath = $candidate
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($GodotPath) -or -not (Test-Path -LiteralPath $GodotPath)) {
    throw "找不到 Godot。请使用 -GodotPath 指定 Godot 可执行文件。"
}

$domainOutput = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m1_tests.gd 2>&1 | Out-String)
Write-Output $domainOutput
if ($LASTEXITCODE -ne 0) {
    throw "第一层领域规则测试失败"
}

$yard = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m7_tests.gd 2>&1 | Out-String)
Write-Output $yard
if ($LASTEXITCODE -ne 0 -or $yard -notmatch "M7 checks: [1-9][0-9]*, failures: 0" -or $yard -match "ERROR:|instances were leaked") {
    throw "M7 旧货场与敌人专项验证失败"
}

$squad = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m8_tests.gd 2>&1 | Out-String)
Write-Output $squad
if ($LASTEXITCODE -ne 0 -or $squad -notmatch "M8 checks: [1-9][0-9]*, failures: 0" -or $squad -match "ERROR:|instances were leaked") {
    throw "M8 小队专项验证失败"
}

$m9 = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m9_tests.gd 2>&1 | Out-String)
Write-Output $m9
if ($LASTEXITCODE -ne 0 -or $m9 -notmatch "M9 checks: [1-9][0-9]*, failures: 0" -or $m9 -match "ERROR:|instances were leaked") {
    throw "M9 搜刮、负重与结算专项验证失败"
}

$m10 = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m10_tests.gd 2>&1 | Out-String)
Write-Output $m10
if ($LASTEXITCODE -ne 0 -or $m10 -notmatch "M10 checks: [1-9][0-9]*, failures: 0" -or $m10 -match "ERROR:|instances were leaked") {
    throw "M10 经营、生产、往返与救援验证失败"
}

$architecture = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_architecture_tests.gd 2>&1 | Out-String)
Write-Output $architecture
if ($LASTEXITCODE -ne 0 -or $architecture -notmatch "M8.5 checks: [1-9][0-9]*, failures: 0" -or $architecture -match "ERROR:|instances were leaked") {
    throw "M8.5 架构与数据扩展验证失败"
}

$slot = "run_" + [Guid]::NewGuid().ToString("N")
foreach ($phase in @("write", "read")) {
    $settings = (& $GodotPath --headless --path (Get-Location).Path --quit-after 100 --script res://tests/run_settings_resume.gd -- $phase $slot 2>&1 | Out-String)
    Write-Output $settings
    if ($LASTEXITCODE -ne 0 -or $settings -notmatch "Settings passed: $phase" -or $settings -match "ERROR:") {
        throw "W04 设置持久化验证失败 $phase"
    }
}
foreach ($phase in @("write", "read")) {
    $economyResume = (& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m10_resume.gd -- $phase $slot 2>&1 | Out-String)
    Write-Output $economyResume
    if ($LASTEXITCODE -ne 0 -or $economyResume -notmatch "M10 resume passed: $phase" -or $economyResume -match "ERROR:") {
        throw "M10 经营跨进程恢复失败 $phase"
    }
}
foreach ($phase in @("departure", "extraction", "yard", "relay", "finished")) {
    $resume = (& $GodotPath --headless --path (Get-Location).Path --quit-after 100 --script res://tests/run_m5_resume.gd -- $phase $slot 2>&1 | Out-String)
    Write-Output $resume
    if ($LASTEXITCODE -ne 0 -or $resume -notmatch "M5 resume passed: $phase" -or $resume -match "ERROR:") {
        throw "M5 退出恢复验证失败 $phase"
    }
}

$sceneOutput = (& $GodotPath --headless --path (Get-Location).Path --quit-after 1800 --scene res://tests/SceneValidation.tscn 2>&1 | Out-String)
Write-Output $sceneOutput
if ($LASTEXITCODE -ne 0 -or $sceneOutput -notmatch "Headless scene validation passed" -or $sceneOutput -match "ERROR:|SCRIPT ERROR|instances were leaked") {
    throw "第二层场景交互测试失败"
}

$startupOutput = (& $GodotPath --headless --path (Get-Location).Path --quit-after 3 2>&1 | Out-String)
Write-Output $startupOutput
if ($LASTEXITCODE -ne 0) {
    throw "第三层启动检查失败"
}

$editorOutput = (& $GodotPath --headless --editor --path (Get-Location).Path --quit 2>&1 | Out-String)
Write-Output $editorOutput
if ($LASTEXITCODE -ne 0) {
    throw "第三层脚本解析扫描失败"
}

$diagnosticPatterns = @(
    "ERROR:",
    "instances were leaked",
    "SCRIPT ERROR",
    "Parse Error",
    "Integer used when an enum value is expected",
    "Object is locked and can't be freed",
    "Attempted to free a locked object"
)
foreach ($pattern in $diagnosticPatterns) {
    if ($domainOutput -match $pattern -or $sceneOutput -match $pattern -or $startupOutput -match $pattern -or $editorOutput -match $pattern) {
        throw "第三层诊断扫描发现: $pattern"
    }
}

Write-Output "Three-layer headless validation passed"
