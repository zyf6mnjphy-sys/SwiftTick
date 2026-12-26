# Run against a built (or installed) executable via UTF-8 stdio pipes.
param([string]$Exe = (Join-Path $PSScriptRoot 'build\SwiftTick.exe'))
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ('SwiftTick-pipes-' + [guid]::NewGuid().ToString('N'))
$clients = @()
function New-TestClient {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.Arguments = '--mcp'
    $psi.RedirectStandardOutput = $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $psi.EnvironmentVariables['SWIFTTICK_DATA_DIR'] = $root
    $client = [Diagnostics.Process]::Start($psi)
    $script:clients += $client
    return $client
}
function Send-TestCall($Client, $Name, $Fields) {
    $request = @{jsonrpc='2.0';id=7;method='tools/call';params=@{name=$Name;arguments=$Fields}}
    $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $request -Depth 10 -Compress) + "`n")
    $Client.StandardInput.BaseStream.Write($bytes,0,$bytes.Length)
    $Client.StandardInput.BaseStream.Flush()
}
function Read-TestCall($Client) {
    $result = $Client.StandardOutput.ReadLineAsync()
    if (!$result.Wait(15000)) { throw 'Timeout' }
    $rpc = $result.Result | ConvertFrom-Json
    if ($rpc.id -ne 7 -or $rpc.error -or $rpc.result.isError) { throw $result.Result }
    return ($rpc.result.content[0].text | ConvertFrom-Json)
}
try {
    $first = New-TestClient
    $title = [char]0x9a8c + [string][char]0x8bc1
    Send-TestCall $first create_task @{title="$title tomorrow 09:00 !3 #home";subtasks=@('foo')}
    $task = Read-TestCall $first
    if ($task.title -ne $title -or $task.priority -ne 3) { throw 'Quick add failed' }
    $workers = @(1..5 | ForEach-Object { New-TestClient })
    foreach ($worker in $workers) {
        Send-TestCall $worker update_task @{id=$task.id;add_subtasks=@("parallel-$($worker.Id)")}
    }
    foreach ($worker in $workers) { Read-TestCall $worker | Out-Null }
    Send-TestCall $first get_task @{id=$task.id}
    $final = Read-TestCall $first
    if ($final.subtasks.Count -ne 6) { throw 'Lost a concurrent update' }
    Write-Output 'SwiftTick MCP stdio / concurrent updates OK'
} finally {
    foreach ($client in $clients) {
        $client.StandardInput.Close()
        if (!$client.WaitForExit(5000)) { $client.Kill() }
        $client.Dispose()
    }
    if (Test-Path -LiteralPath $root) { [IO.Directory]::Delete($root,$true) }
}
