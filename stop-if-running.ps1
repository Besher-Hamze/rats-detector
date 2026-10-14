$ErrorActionPreference = "SilentlyContinue"
$ids = [System.Collections.Generic.List[int]]::new()

netstat -ano | ForEach-Object {
    if ($_ -match "127\.0\.0\.1:8000\s+\S+\s+LISTENING\s+(\d+)") {
        $ids.Add([int]$Matches[1])
    }
}

$unique = @($ids | Select-Object -Unique)
if ($unique.Count -eq 0) {
    exit 2
}

$ours = @()
foreach ($id in $unique) {
    $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$id"
    if ($proc -and $proc.CommandLine -like "*app.main:app*") {
        $ours += $proc
    }
}

if ($ours.Count -eq 0) {
    exit 3
}

foreach ($proc in $ours) {
    $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($proc.ParentProcessId)"
    if ($parent -and $parent.CommandLine -like "*app.main:app*") {
        Stop-Process -Id $parent.ProcessId -Force
    }
    Stop-Process -Id $proc.ProcessId -Force
}

exit 0
