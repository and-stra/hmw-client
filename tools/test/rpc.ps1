param([string]$Method, [string]$Json = '{}', [int]$Port = 27270, [int]$Timeout = 30)
$body = '{"method":"' + $Method + '","params":' + $Json + '}'
try {
    $r = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $Timeout
    $r | ConvertTo-Json -Depth 8 -Compress
} catch { "no answer: $($_.Exception.Message)" }
