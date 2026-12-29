$ErrorActionPreference = "Stop"
$ProjectRoot = $PSScriptRoot
$ApiPath = Join-Path $ProjectRoot "apps\api"
$WebPath = Join-Path $ProjectRoot "apps\web"
$ComposeFile = Join-Path $ProjectRoot "docker-compose.yml"

function Stop-WithError($Message) {
    Write-Host "`n$Message" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}
function Test-TcpPort($Port) {
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $async = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne(1000, $false)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false }
    finally { $client.Dispose() }
}

Write-Host "`n======================================" -ForegroundColor Cyan
Write-Host "       PROMETEY - START CENTER" -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan

if (!(Test-Path $ComposeFile)) { Stop-WithError "docker-compose.yml not found!" }
if (!(Test-Path (Join-Path $ApiPath "package.json")) -or !(Test-Path (Join-Path $WebPath "package.json"))) {
    Stop-WithError "Application files not found!"
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Stop-WithError "Docker CLI not found. Install Docker Desktop." }

Write-Host "`n[1/5] Checking Docker Desktop..." -ForegroundColor Yellow
if (-not (Get-Process -Name "Docker Desktop" -ErrorAction SilentlyContinue)) {
    $candidates = @(
        "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe",
        "$env:LOCALAPPDATA\Programs\Docker\Docker\Docker Desktop.exe"
    )
    $exe = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $exe) { Stop-WithError "Docker Desktop executable not found. Start it manually." }
    Start-Process -FilePath $exe
}
$ready = $false
for ($i = 0; $i -lt 60; $i++) {
    docker info *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $ready) { Stop-WithError "Docker Engine did not become ready within 120 seconds." }
Write-Host "Docker Engine is ready." -ForegroundColor Green

Write-Host "`n[2/5] Starting PostgreSQL and Mosquitto..." -ForegroundColor Yellow
docker compose -f $ComposeFile up -d --wait postgres mosquitto
if ($LASTEXITCODE -ne 0) { Stop-WithError "Container startup failed. Check docker compose logs." }
Write-Host "Containers are running." -ForegroundColor Green

Write-Host "`n[3/5] Checking MQTT..." -ForegroundColor Yellow
$mqttReady = $false
for ($i = 0; $i -lt 20; $i++) {
    if (Test-TcpPort 1883) { $mqttReady = $true; break }
    Start-Sleep -Seconds 1
}
if (-not $mqttReady) { Stop-WithError "MQTT is not responding on port 1883. Check Mosquitto logs." }
Write-Host "MQTT broker is available on port 1883." -ForegroundColor Green

Write-Host "`n[4/5] Starting Backend..." -ForegroundColor Yellow
if (-not (Test-TcpPort 3000)) {
    Start-Process powershell.exe -WorkingDirectory $ApiPath -ArgumentList @(
        "-NoExit", "-Command",
        "Write-Host 'PROMETEY BACKEND' -ForegroundColor Cyan; npm.cmd run start:dev"
    )
} else { Write-Host "Backend already running on port 3000." -ForegroundColor Yellow }

Write-Host "`n[5/5] Starting Frontend..." -ForegroundColor Yellow
if (-not (Test-TcpPort 5173)) {
    Start-Process powershell.exe -WorkingDirectory $WebPath -ArgumentList @(
        "-NoExit", "-Command",
        "Write-Host 'PROMETEY FRONTEND' -ForegroundColor Cyan; npm.cmd run dev"
    )
} else { Write-Host "Frontend already running on port 5173." -ForegroundColor Yellow }

Start-Sleep -Seconds 3
Start-Process "http://localhost:5173"
Write-Host "`nPROMETEY STARTED!" -ForegroundColor Green
Write-Host "Frontend: http://localhost:5173"
Write-Host "Backend:  http://localhost:3000"
Write-Host "Database: localhost:5432"
Write-Host "MQTT:     localhost:1883"
Write-Host "For devices, use this PC's LAN IP and port 1883."
Write-Host "Do not expose anonymous MQTT to the public Internet."
Read-Host "`nPress Enter to close this window"
