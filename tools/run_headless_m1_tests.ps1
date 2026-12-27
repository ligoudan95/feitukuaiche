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

& $GodotPath --headless --path (Get-Location).Path --script res://tests/run_m1_tests.gd
exit $LASTEXITCODE
