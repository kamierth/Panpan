# Pass the default provider credentials to this WSL invocation only.
$previous = $env:WSLENV
try {
    $env:WSLENV = (@('DEEPSEEK_API_KEY/u','DEEPSEEK_MODEL/u',$previous) | Where-Object { $_ }) -join ':'
    if (!$env:DEEPSEEK_API_KEY) { Write-Warning 'Default DeepSeek is unavailable without DEEPSEEK_API_KEY.' }
    wsl.exe --cd $PSScriptRoot -e bash run.sh
    if ($LASTEXITCODE) { throw "Panpan exited with status $LASTEXITCODE" }
} finally {
    $env:WSLENV = $previous
}
