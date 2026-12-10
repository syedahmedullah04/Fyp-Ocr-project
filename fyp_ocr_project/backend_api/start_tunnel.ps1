# HarfScan tunnel (started by start_tunnel.bat).
#  1. waits until the server answers on http://localhost:8000/health
#  2. opens a Cloudflare quick tunnel over HTTP/2 (works on Wi-Fi networks
#     that block UDP/QUIC, where the default protocol hangs)
#  3. if no address appears within 60 s, or the tunnel stops, it starts again
#  4. prints the https address, copies it to the clipboard and checks that it
#     really reaches the server
$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$log = Join-Path $PSScriptRoot 'tunnel.log'

function Test-Health([string]$url, [int]$timeout = 5) {
    try { return (Invoke-WebRequest -UseBasicParsing -TimeoutSec $timeout "$url/health").StatusCode -eq 200 }
    catch { return $false }
}

if (-not (Get-Command cloudflared -ErrorAction SilentlyContinue)) {
    Write-Host 'cloudflared is not installed. Install it with:' -ForegroundColor Red
    Write-Host '    winget install --id Cloudflare.cloudflared'
    Write-Host 'then open a new window and run start_tunnel.bat again.'
    exit 1
}

# 1. wait for the server (it needs about 45 s to load its models)
if (-not (Test-Health 'http://localhost:8000' 3)) {
    Write-Host 'Waiting for the HarfScan server on http://localhost:8000 ...' -ForegroundColor Yellow
    Write-Host '(start it with start_server.bat; loading the models takes about 45 s)'
    while (-not (Test-Health 'http://localhost:8000' 3)) { Start-Sleep -Seconds 3; Write-Host -NoNewline '.' }
    Write-Host ''
}
Write-Host 'Server is running.' -ForegroundColor Green

$attempt = 0
while ($true) {
    $attempt++
    Remove-Item $log -ErrorAction SilentlyContinue
    Write-Host ''
    Write-Host "Opening the tunnel (attempt $attempt) ..." -ForegroundColor Cyan
    $proc = Start-Process cloudflared -PassThru -NoNewWindow -RedirectStandardError "$log.err" -ArgumentList @(
        'tunnel', '--no-autoupdate', '--protocol', 'http2', '--logfile', $log, '--url', 'http://localhost:8000')

    # 2. wait up to 60 s for the address
    $url = $null
    for ($i = 0; $i -lt 60 -and -not $proc.HasExited; $i++) {
        Start-Sleep -Seconds 1
        $m = Select-String -Path $log -Pattern 'https://[a-z0-9-]+\.trycloudflare\.com' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($m) { $url = $m.Matches[0].Value; break }
    }
    if (-not $url) {
        Write-Host 'No tunnel address after 60 s - trying again.' -ForegroundColor Yellow
        $err = Select-String -Path $log -Pattern '"level":"(error|fatal)"' -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($err) { Write-Host "Last error: $($err.Line)" -ForegroundColor DarkYellow }
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 5
        continue
    }

    # 3. show it and copy it
    try { Set-Clipboard -Value $url } catch { }
    Write-Host ''
    Write-Host '  ======================================================================' -ForegroundColor Green
    Write-Host "   Tunnel address:  $url" -ForegroundColor Green
    Write-Host '   (copied to the clipboard) Type it in the app:' -ForegroundColor Green
    Write-Host '   Settings > Server address > Save & test' -ForegroundColor Green
    Write-Host '   The address is NEW every time the tunnel starts.' -ForegroundColor Green
    Write-Host '  ======================================================================' -ForegroundColor Green

    # 4. check that the address reaches the server (DNS can take ~30 s)
    $ok = $false
    for ($i = 0; $i -lt 12 -and -not $proc.HasExited; $i++) {
        if (Test-Health $url 10) { $ok = $true; break }
        Start-Sleep -Seconds 5
    }
    if ($ok) { Write-Host 'Checked: the tunnel reaches the server. Keep this window open.' -ForegroundColor Green }
    else { Write-Host 'The address does not answer yet; it may need another minute.' -ForegroundColor Yellow }

    $proc.WaitForExit()
    Write-Host ''
    Write-Host 'The tunnel stopped - starting it again in 5 s (the address will change).' -ForegroundColor Yellow
    Start-Sleep -Seconds 5
}
