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

$sceneOutput = (& $GodotPath --headless --path (Get-Location).Path --scene res://tests/SceneValidation.tscn 2>&1 | Out-String)
Write-Output $sceneOutput
if ($LASTEXITCODE -ne 0) {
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
