#requires -Version 5.1
<#
SafePassage (ReliefRoute) on one PC, needing only Git and Docker Desktop.

  .\start_local.bat                 start everything, then open http://localhost:3000
  .\start_local.bat -Demo           the same, with simulated drivers for a presentation (stays on until -DemoOff)
  .\start_local.bat -DemoOff        remove the simulated drivers and start normally
  .\start_local.bat -DataDir D:\maps   keep the map data somewhere else (remembered in safepassage.env)
  .\status_local.bat                health of every service
  .\stop_local.bat                  stop this project's containers; all data is kept

Other switches: -NoBrowser, -Rebuild (rebuild the images), -RefreshMap (download today's map),
-SkipResourceChecks.
Settings and API keys: safepassage.env, created on first run from env\local.env.example.
#>
param(
    [ValidateSet("start", "stop", "status")][string]$Action = "start",
    [switch]$Demo,
    [switch]$DemoOff,
    [string]$DataDir,
    [switch]$NoBrowser,
    [switch]$Rebuild,
    [switch]$RefreshMap,
    [switch]$SkipResourceChecks
)

# Native programs report failure by exit code, which every call below checks. "Stop" would turn their
# ordinary progress output on stderr into a terminating error in Windows PowerShell.
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

$repo = $PSScriptRoot
$envFile = Join-Path $repo "safepassage.env"
$template = Join-Path $repo "env\local.env.example"
$composeFiles = @("-f", (Join-Path $repo "infra\deploy\docker-compose.prod.yml"),
                  "-f", (Join-Path $repo "infra\deploy\docker-compose.quickstart.yml"))
$project = "safepassage"
$url = "http://localhost:3000"
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:step = "starting"

class LaunchError : System.Exception { LaunchError([string]$m) : base($m) {} }

function Say($text) { Write-Host $text }
function Step($text) { $script:step = $text; Write-Host ""; Write-Host "==> $text" -ForegroundColor Cyan }
function Note($text) { Write-Host "    $text" }
function Warn($text) { Write-Host "    WARNING: $text" -ForegroundColor Yellow }
function Fail($text) { throw [LaunchError]::new($text) }

# ---------------------------------------------------------------- env file

function Read-EnvFile($path) {
    $values = [ordered]@{}
    if (Test-Path -LiteralPath $path) {
        foreach ($line in [IO.File]::ReadAllLines($path)) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $values[$Matches[1]] = $Matches[2].Trim() }
        }
    }
    return $values
}

function Set-EnvValue($name, $value) {
    $lines = [System.Collections.Generic.List[string]]::new()
    $found = $false
    foreach ($line in [IO.File]::ReadAllLines($envFile)) {
        if ($line -match "^\s*$name=") { $lines.Add("$name=$value"); $found = $true } else { $lines.Add($line) }
    }
    if (-not $found) { $lines.Add("$name=$value") }
    [IO.File]::WriteAllLines($envFile, $lines, $utf8)
}

function New-Secret([int]$bytes = 32) {
    $buffer = New-Object byte[] $bytes
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($buffer)
    $rng.Dispose()
    return -join ($buffer | ForEach-Object { $_.ToString("x2") })
}

# Creates safepassage.env, or completes it. A value already set is never changed.
function Initialize-EnvFile {
    if (-not (Test-Path -LiteralPath $envFile)) {
        Copy-Item -LiteralPath $template -Destination $envFile
        Note "created safepassage.env"
        # Keys an earlier setup of this checkout already holds. Messaging keys are left out on purpose:
        # they send real SMS and email, so they are only ever set by hand.
        foreach ($old in @("backend\.env", "infra\deploy\local.env")) {
            $previous = Read-EnvFile (Join-Path $repo $old)
            foreach ($name in @("GEMINI_API_KEY", "LLM_MODEL", "FIRMS_MAP_KEY", "LANGFUSE_PUBLIC_KEY", "LANGFUSE_SECRET_KEY")) {
                if ($previous[$name] -and -not (Read-EnvFile $envFile)[$name]) {
                    Set-EnvValue $name $previous[$name]
                    Note "copied $name from $old"
                }
            }
        }
    }
    $have = Read-EnvFile $envFile
    foreach ($entry in (Read-EnvFile $template).GetEnumerator()) {
        if (-not $have.Contains($entry.Key)) { Set-EnvValue $entry.Key $entry.Value }
    }
    $have = Read-EnvFile $envFile
    foreach ($name in @("POSTGRES_PASSWORD", "APP_DB_PASSWORD", "REDIS_PASSWORD", "OPERATOR_TOKEN", "ENROLMENT_CODE")) {
        if (-not $have[$name]) {
            $length = if ($name -eq "ENROLMENT_CODE") { 8 } else { 32 }
            Set-EnvValue $name (New-Secret $length)
        }
    }
    if ($DataDir) {
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DataDir)
        Set-EnvValue "DATA_DIR" ($full -replace "\\", "/")
    } elseif (-not $have["DATA_DIR"]) {
        Set-EnvValue "DATA_DIR" ((Join-Path $repo ".safepassage-data") -replace "\\", "/")
    }
    if ($Demo) { Set-EnvValue "DEMO_FLEET" "true" }
}

# ---------------------------------------------------------------- docker

function Invoke-Compose {
    $envValues = Read-EnvFile $envFile
    $profiles = if ($envValues["DEMO_FLEET"] -eq "true") { @("--profile", "demo") } else { @() }
    # PowerShell does not hand a function's piped input to the program it runs: it has to be passed on.
    if ($MyInvocation.ExpectingInput) {
        $input | & docker compose -p $project @composeFiles --env-file $envFile @profiles @args
    } else {
        & docker compose -p $project @composeFiles --env-file $envFile @profiles @args
    }
}

# Runs a compose command and stops the launcher if it fails.
function Invoke-ComposeChecked([string]$what) {
    Invoke-Compose @args
    if ($LASTEXITCODE -ne 0) { Fail "$what failed (docker compose exit code $LASTEXITCODE). The output above says why." }
}

function Test-DockerUp {
    & docker version --format "{{.Server.Version}}" 2>$null | Out-Null
    return $LASTEXITCODE -eq 0
}

function Assert-Docker {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Fail "Docker is not installed. Install Docker Desktop (https://www.docker.com/products/docker-desktop/), then run this again."
    }
    $version = (& docker compose version --short 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $version) { Fail "Docker Compose v2 is missing. Update Docker Desktop." }
    if ([version]($version -replace '^v', '' -replace '[-+].*$', '') -lt [version]"2.24.0") {
        Fail "Docker Compose $version is too old: 2.24 or later is needed. Update Docker Desktop."
    }
    if (-not (Test-DockerUp)) {
        Note "Docker Desktop is not running; starting it (this can take a few minutes)"
        & docker desktop start --timeout 300 | Out-Null
        if (-not (Test-DockerUp)) { Fail "Docker Desktop is not running. Start it, wait for 'Engine running', then run this again." }
    }
}

function Get-DockerDataFolder {
    foreach ($key in Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss -ErrorAction SilentlyContinue) {
        $distro = Get-ItemProperty $key.PSPath
        if ($distro.DistributionName -like "docker-desktop*") { return ($distro.BasePath -replace '^\\\\\?\\', '') }
    }
    return $env:LOCALAPPDATA
}

function Get-FreeGB($path) {
    $root = [IO.Path]::GetPathRoot($path)
    try { return [math]::Round((New-Object IO.DriveInfo($root)).AvailableFreeSpace / 1GB, 1) } catch { return $null }
}

# Where WSL keeps the Docker VM's swap file: %TEMP% unless .wslconfig moves it.
function Get-SwapFolder {
    $config = Join-Path $env:USERPROFILE ".wslconfig"
    if (Test-Path -LiteralPath $config) {
        $line = Select-String -LiteralPath $config -Pattern '^\s*swapFile\s*=\s*(.+?)\s*$' | Select-Object -First 1
        if ($line) { return ($line.Matches[0].Groups[1].Value -replace '\\\\', '\') }
    }
    return $env:TEMP
}

function Test-ImagesBuilt {
    foreach ($image in @("safepassage-backend", "safepassage-frontend", "safepassage-mapdata")) {
        & docker image inspect $image --format "ok" 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { return $false }
    }
    return $true
}

# Memory Windows can still give to programs (RAM plus pagefile). Nothing if it cannot even be read.
function Get-FreeCommitGB {
    try { return [math]::Round((Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreeVirtualMemory / 1MB, 1) } catch { return $null }
}

function Assert-Resources {
    if ($SkipResourceChecks) { Warn "resource checks skipped"; return }
    $data = (Read-EnvFile $envFile)["DATA_DIR"]
    $firstBuild = -not (Test-ImagesBuilt)
    $haveMap = Test-Path -LiteralPath (Join-Path $data "southern-zone-latest.osm.pbf")
    $problems = @()

    $need = @{ "the map data drive ($data)" = @($data, $(if ($haveMap) { 0.5 } else { 2.5 }))
               "the drive holding Docker's disk" = @((Get-DockerDataFolder), $(if ($firstBuild) { 12 } else { 3 }))
               "the drive holding the Docker VM's swap file ($(Get-SwapFolder))" = @((Get-SwapFolder), 3) }
    foreach ($item in $need.GetEnumerator()) {
        $free = Get-FreeGB $item.Value[0]
        if ($null -ne $free -and $free -lt $item.Value[1]) {
            $problems += "$($item.Key) has $free GB free; $($item.Value[1]) GB is needed."
        }
    }

    # No answer means the docker program itself failed: that says nothing about its memory setting.
    $bytes = (& docker info --format "{{.MemTotal}}" 2>$null) -as [double]
    if ($LASTEXITCODE -ne 0 -or -not $bytes) { Fail "The docker info command failed (exit code $LASTEXITCODE). Check that Docker Desktop says 'Engine running', then run this again." }
    $memory = $bytes / 1GB
    if ($memory -lt 3.5) { $problems += "Docker has only $([math]::Round($memory, 1)) GB of memory; 6 GB or more is needed. With WSL 2, set memory= in $env:USERPROFILE\.wslconfig, then run wsl --shutdown." }
    elseif ($memory -lt 5.5) { Warn "Docker has $([math]::Round($memory, 1)) GB of memory; 6 GB or more is recommended. Builds or routing may fail." }
    $commit = Get-FreeCommitGB
    if ($firstBuild -and $null -ne $commit -and $commit -lt 4) { Warn "Windows has only $commit GB of memory left to give out. Close large programs, or Docker's virtual machine may crash mid-build." }

    if ($problems) {
        Fail (($problems -join "`n    ") + "`n    Free space, move the map data with -DataDir, or see 'Troubleshooting' in README.md. -SkipResourceChecks overrides.")
    }
}

function Assert-Port {
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort 3000 -ErrorAction SilentlyContinue)
    if (-not $listeners) { return }
    $ours = Invoke-Compose ps --status running --quiet caddy 2>$null
    if ($ours) { return }
    $owners = ($listeners | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique) -join ", "
    $containers = (& docker ps --filter "publish=3000" --format "{{.Names}}") -join ", "
    if ($containers) { $owners = "container(s) $containers" }
    Fail "Port 3000 is already in use by $owners. Stop it (for this repo's other stacks: .\infra\dev\stack.ps1 down or prod-down), then run this again."
}

# ---------------------------------------------------------------- build and start

function Get-SourceHash {
    $paths = @("contracts\python", "backend\app", "backend\migrations", "backend\requirements", "contracts\db",
               "frontend\src", "frontend\public", "frontend\scripts", "frontend\package.json", "frontend\package-lock.json",
               "frontend\next.config.ts", "frontend\tsconfig.json", "infra\deploy", "infra\local", "infra\osm", "infra\valhalla")
    $files = foreach ($p in $paths) {
        $full = Join-Path $repo $p
        if (Test-Path -LiteralPath $full -PathType Container) { Get-ChildItem -LiteralPath $full -Recurse -File -Force }
        elseif (Test-Path -LiteralPath $full) { Get-Item -LiteralPath $full }
    }
    $lines = $files |
        Where-Object { $_.FullName -notmatch '\\(__pycache__|maplibre|reliefroute_contracts\.egg-info)\\' -and $_.Name -notlike "*.env" } |
        Sort-Object FullName |
        ForEach-Object { "$($_.FullName.Substring($repo.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }
    $lines += (Read-EnvFile $envFile)["REGION_BBOX"]
    $sha = [System.Security.Cryptography.SHA256]::Create()
    return -join ($sha.ComputeHash($utf8.GetBytes(($lines -join "`n"))) | ForEach-Object { $_.ToString("x2") })
}

function Build-Images {
    Step "Building the application images"
    $data = (Read-EnvFile $envFile)["DATA_DIR"]
    $stamp = Join-Path $data "images.stamp"
    $hash = Get-SourceHash
    if (-not $Rebuild -and (Test-ImagesBuilt) -and (Test-Path -LiteralPath $stamp) -and ([IO.File]::ReadAllText($stamp) -eq $hash)) {
        Note "unchanged since the last start"
        return
    }
    # One at a time: building them together needs more memory than many laptops have to spare.
    foreach ($service in @("mapdata", "api", "frontend")) {
        Note "building $service"
        Invoke-ComposeChecked "Building the $service image" --profile tools build $service
    }
    [IO.File]::WriteAllText($stamp, $hash, $utf8)
}

function Get-ServiceStates {
    $states = @{}
    foreach ($line in (Invoke-Compose ps -a --format json 2>$null)) {
        if (-not $line) { continue }
        foreach ($c in @($line | ConvertFrom-Json)) { $states[$c.Service] = $c }
    }
    return $states
}

# Waits until each service is running and, where it has a health check, healthy.
function Wait-Services([string[]]$services, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ($true) {
        $states = Get-ServiceStates
        $waiting = @($services | Where-Object {
            $c = $states[$_]
            -not $c -or $c.State -ne "running" -or ($c.Health -and $c.Health -ne "healthy")
        })
        if (-not $waiting) { return }
        foreach ($name in $waiting) {
            if ($states[$name] -and $states[$name].State -in @("exited", "dead", "restarting")) {
                $script:failedServices = @($name)
                Fail "The $name service stopped while starting (state: $($states[$name].State))."
            }
        }
        if ((Get-Date) -gt $deadline) {
            $script:failedServices = $waiting
            Fail "Not healthy after $seconds seconds: $($waiting -join ', ')."
        }
        Start-Sleep -Seconds 5
    }
}

function Test-Route {
    # The router's reply to a truck route from Vijayawada to Guntur, the same call the planner makes.
    # Nothing comes back while the router is not listening yet.
    $body = '{"locations":[{"lat":16.5062,"lon":80.648},{"lat":16.3067,"lon":80.4365}],"costing":"truck"}'
    $answer = $body | Invoke-Compose exec -T valhalla curl -sS --max-time 60 -X POST http://localhost:8002/route -H "Content-Type: application/json" --data-binary "@-" 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    try { return (($answer -join "") | ConvertFrom-Json) } catch { return $null }
}

# A changed REGION_BBOX may leave the test route's two towns outside the map.
function Test-RouteInRegion {
    $box = @((Read-EnvFile $envFile)["REGION_BBOX"] -split "," | ForEach-Object { [double]$_ })
    return $box[0] -le 80.4365 -and $box[1] -le 16.3067 -and $box[2] -ge 80.648 -and $box[3] -ge 16.5062
}

function Wait-Router {
    $script:failedServices = @("valhalla")
    $deadline = (Get-Date).AddMinutes(60)
    $started = Get-Date
    $lastNote = Get-Date
    $refusals = 0
    while ($true) {
        $reply = Test-Route
        if ($reply.trip) { $script:failedServices = @(); return "Vijayawada to Guntur: $($reply.trip.summary.length) km" }
        if ($reply.error) {
            # The router is listening, so its road graph is built: more waiting will not change its answer.
            if (-not (Test-RouteInRegion)) { $script:failedServices = @(); return "no test route: REGION_BBOX leaves out Vijayawada and Guntur" }
            $refusals++
            if ($refusals -ge 6) {
                Fail "The router is running but refuses the test route: $($reply.error). Its log is below; .\start_local.bat -RefreshMap downloads the map again."
            }
        }
        $state = (Get-ServiceStates)["valhalla"]
        if (-not $state -or $state.State -ne "running") { Fail "The router stopped while building its road graph. Low memory is the usual reason." }
        if ([int](& docker inspect --format "{{.RestartCount}}" $state.ID 2>$null) -gt 2) {
            Fail "The router keeps restarting while building its road graph."
        }
        if ((Get-Date) -gt $deadline) { Fail "The router did not answer within 60 minutes." }
        if (((Get-Date) - $lastNote).TotalSeconds -ge 60) {
            $lastNote = Get-Date
            Note "still building the road graph ($([int]((Get-Date) - $started).TotalMinutes) min; the first run takes 5 to 20)"
        }
        Start-Sleep -Seconds 10
    }
}

function Get-Json($address) {
    try { return Invoke-RestMethod -Uri $address -TimeoutSec 15 } catch { return $null }
}

function Test-Web {
    $problems = @()
    try { if ((Invoke-WebRequest -Uri "$url/" -UseBasicParsing -TimeoutSec 20).StatusCode -ne 200) { $problems += "$url did not answer 200" } }
    catch { $problems += "$url is not answering: $($_.Exception.Message)" }
    $health = Get-Json "$url/health"
    if (-not $health -or $health.status -ne "ok" -or $health.checks.postgres -ne "ok" -or $health.checks.redis -ne "ok") {
        $problems += "/health does not report PostgreSQL and Redis as ok"
    }
    if ($null -eq (Get-Json "$url/api/status").hazards_active) { $problems += "/api/status is not answering through the web address" }
    return $problems
}

function Start-Stack {
    Step "Checking Docker"
    Assert-Docker
    Step "Preparing settings"
    $previousData = (Read-EnvFile $envFile)["DATA_DIR"]
    Initialize-EnvFile
    $settings = Read-EnvFile $envFile
    $data = $settings["DATA_DIR"]
    Note "settings: safepassage.env    map data: $data"
    if (-not $settings["GEMINI_API_KEY"]) { Note "no GEMINI_API_KEY: plans will use the labelled RULE-BASED text" }

    Step "Checking disk, memory and port 3000"
    try { Assert-Resources } catch {
        if ($DataDir) { Set-EnvValue "DATA_DIR" $previousData }  # a folder that was turned down is not remembered
        throw
    }
    New-Item -ItemType Directory -Force $data -ErrorAction Stop | Out-Null
    # The default folder sits inside the checkout: it ignores itself, so map files never show up in git.
    if (($data -replace "\\", "/").StartsWith(($repo -replace "\\", "/") + "/", [StringComparison]::OrdinalIgnoreCase)) {
        [IO.File]::WriteAllText((Join-Path $data ".gitignore"), "*`n", $utf8)
    }
    Assert-Port
    Invoke-ComposeChecked "Reading the Compose files" config --quiet

    if ($DemoOff) { Stop-Demo }
    $settings = Read-EnvFile $envFile

    Build-Images

    Step "Downloading the database, cache, web server and router images"
    Invoke-ComposeChecked "Downloading images (check the internet connection)" pull --quiet --policy missing db redis caddy valhalla

    Step "Preparing map data (first run downloads about 560 MB)"
    if ($RefreshMap) { $env:REFRESH_MAP = "1"; Invoke-Compose stop valhalla | Out-Null }
    $env:ROUTER_RUNNING = if (Invoke-Compose ps --status running --quiet valhalla 2>$null) { "1" } else { "0" }
    Invoke-ComposeChecked "Preparing the map data" --profile tools run --rm mapdata

    Step "Starting PostgreSQL and Redis"
    $script:failedServices = @("db", "redis")
    Invoke-ComposeChecked "Starting PostgreSQL and Redis" up -d db redis
    Wait-Services @("db", "redis") 240
    # The password is fixed when the database volume is first made. If safepassage.env was recreated since,
    # bring the database in line: this uses the socket inside the container, which needs no password.
    $password = $settings["POSTGRES_PASSWORD"]
    "ALTER USER reliefroute PASSWORD '$($password -replace "'", "''")';" |
        Invoke-Compose exec -T db psql -U reliefroute -d reliefroute -q -v ON_ERROR_STOP=1
    if ($LASTEXITCODE -ne 0) { Fail "Could not set the database password." }

    Step "Starting the router"
    $script:failedServices = @("valhalla")
    Invoke-ComposeChecked "Starting the router" up -d valhalla
    $routing = Wait-Router
    $changed = Invoke-Compose exec -T -e VALHALLA_CONFIG=/custom_files/valhalla.json valhalla python3 /opt/raise_limits.py
    if ($LASTEXITCODE -ne 0) { Fail "Could not raise the router's limits for hazard polygons." }
    if ($changed -contains "changed") {
        Note "raised the limits for hazard polygons; restarting the router"
        Invoke-ComposeChecked "Restarting the router" restart valhalla
        $routing = Wait-Router
    }
    Invoke-Compose exec -T valhalla touch /custom_files/tiles.ok
    Note "router ready ($routing)"

    Step "Running database migrations"
    $script:failedServices = @("db")
    Invoke-ComposeChecked "Database migration" run --rm migrate

    Step "Starting the API, workers and web app"
    $script:failedServices = @("api", "ingestion", "brain", "frontend", "caddy")
    $services = @("api", "ingestion", "brain", "frontend", "caddy")
    if ($settings["DEMO_FLEET"] -eq "true") { $services += "demo-fleet" }
    Invoke-ComposeChecked "Starting the application" up -d @services
    Wait-Services $services 420

    Step "Checking the application"
    $problems = @()
    foreach ($attempt in 1..12) {
        $problems = @(Test-Web)
        if (-not $problems) { break }
        Start-Sleep -Seconds 5
    }
    if ($problems) { Fail ($problems -join "; ") }

    $status = Get-Json "$url/api/status"
    Say ""
    Write-Host "SafePassage is ready: $url" -ForegroundColor Green
    # On a new database the workers may not have finished a first poll yet.
    Note $(if ($status.sources_total) { "live sources: $($status.sources_fresh) of $($status.sources_total) on time (see Data Sources)" } else { "live sources: still being fetched (see Data Sources)" })
    Note "on a new database, wait about 10 minutes before a drill: hospitals, schools and ration stock are still loading"
    if ($settings["APP_ENV"] -eq "production") {
        Note "APP_ENV=production: approve the first duty officer with OPERATOR_TOKEN from safepassage.env"
    } else {
        Note "create an account on the Sign up page; it works at once"
    }
    if ($settings["DEMO_FLEET"] -eq "true") {
        Write-Host "    DEMO MODE: the drivers, number plates and truck GPS are SIMULATED. Turn off: .\start_local.bat -DemoOff" -ForegroundColor Yellow
    }
    Note "status: .\status_local.bat    stop: .\stop_local.bat"
    if (-not $NoBrowser) { Start-Process $url }
}

# Removes the simulated trucks while the API that knows about them is still in demo mode.
function Stop-Demo {
    $settings = Read-EnvFile $envFile
    if ($settings["DEMO_FLEET"] -ne "true") { return }
    Step "Removing the simulated drivers"
    Invoke-Compose stop demo-fleet | Out-Null
    try {
        Invoke-RestMethod -Method Delete -Uri "$url/api/demo" -Headers @{ "X-Operator-Token" = $settings["OPERATOR_TOKEN"] } -TimeoutSec 30 | Out-Null
    } catch {
        Fail "The application must be running to remove the simulated drivers. Run .\start_local.bat first, then .\start_local.bat -DemoOff."
    }
    Invoke-Compose rm -f demo-fleet | Out-Null
    Set-EnvValue "DEMO_FLEET" "false"
}

# ---------------------------------------------------------------- stop and status

function Stop-Stack {
    Assert-Docker
    if (-not (Test-Path -LiteralPath $envFile)) { Say "Nothing to stop: this checkout has not been started."; return }
    Invoke-ComposeChecked "Stopping" --profile demo --profile tools stop
    Say "Stopped. The database, accounts, plans and map data are kept."
}

function Show-Status {
    Assert-Docker
    if (-not (Test-Path -LiteralPath $envFile)) { Fail "Not set up yet. Run .\start_local.bat first." }
    $settings = Read-EnvFile $envFile
    $states = Get-ServiceStates
    $services = @("db", "redis", "valhalla", "api", "ingestion", "brain", "frontend", "caddy")
    if ($settings["DEMO_FLEET"] -eq "true") { $services += "demo-fleet" }
    $bad = 0
    foreach ($name in $services) {
        $c = $states[$name]
        $state = if (-not $c) { "not created" } elseif ($c.Health) { "$($c.State), $($c.Health)" } else { $c.State }
        $ok = $c -and $c.State -eq "running" -and (-not $c.Health -or $c.Health -eq "healthy")
        if (-not $ok) { $bad++ }
        Write-Host ("  {0,-11} {1}" -f $name, $state) -ForegroundColor $(if ($ok) { "Green" } else { "Red" })
    }
    if ($states["valhalla"] -and $states["valhalla"].State -eq "running") {
        $reply = Test-Route
        if ($reply.trip) { Say "  routing     a test route works ($($reply.trip.summary.length) km)" }
        elseif ($reply.error -and -not (Test-RouteInRegion)) { Say "  routing     answering (no test route inside REGION_BBOX)" }
        else { Write-Host "  routing     NOT planning routes" -ForegroundColor Red; $bad++ }
    }
    $problems = @(Test-Web)
    foreach ($p in $problems) { Write-Host "  web         $p" -ForegroundColor Red; $bad++ }
    if (-not $problems) {
        $s = Get-Json "$url/api/status"
        Say "  web         $url, /health and /api/status are ok"
        Say "  sources     $($s.sources_fresh) of $($s.sources_total) live sources on time, $($s.hazards_active) active hazards"
    }
    Say "  AI          $(if ($settings['GEMINI_API_KEY']) { 'Gemini key set' } else { 'no key: RULE-BASED fallback' })"
    if ($settings["DEMO_FLEET"] -eq "true") { Write-Host "  DEMO MODE is on: simulated drivers" -ForegroundColor Yellow }
    if ($bad) { Say ""; Say "$bad problem(s). Logs: docker compose -p $project logs --tail 50 <service>"; exit 1 }
}

# ----------------------------------------------------------------

function Save-FailureLog {
    $names = @($script:failedServices | Where-Object { $_ })
    if (-not $names -or -not (Test-Path -LiteralPath $envFile) -or -not (Test-DockerUp)) { return }
    Say ""
    Say "Last log lines of $($names -join ', '):"
    Invoke-Compose logs --no-color --tail 25 @names
    $data = (Read-EnvFile $envFile)["DATA_DIR"]
    if ($data -and (Test-Path -LiteralPath $data)) {
        $log = Join-Path $data "startup-failure.log"
        Invoke-Compose logs --no-color --tail 500 | Out-File -FilePath $log -Encoding utf8
        Say "Full logs: $log"
    }
}

# Docker's error for this is only "EOF". WSL leaves a report behind, which tells it apart from an ordinary failure.
function Show-VmCrash($since) {
    $report = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Temp\wsl-crashes") -Filter "kernel-panic-*.txt" -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $since } | Sort-Object LastWriteTime | Select-Object -Last 1
    if (-not $report) { return }
    Say ""
    Warn "Docker's Linux virtual machine crashed while this ran. Report: $($report.FullName)"
    Say "    The usual reason is Windows running out of memory to give it, even when the report says 'Hardware Error':"
    Say "      1. Close large programs (browsers, editors), wait a minute, and run the same command again."
    Say "      2. Let Windows size the pagefile itself and keep several GB free on C:"
    Say "         (System Properties > Advanced > Performance > Settings > Advanced > Virtual memory)."
    Say "      3. Or cap Docker's memory: in $env:USERPROFILE\.wslconfig put [wsl2] and memory=4GB, then run wsl --shutdown."
}

$script:failedServices = @()
$started = Get-Date
if ($Demo -and $DemoOff) { Say "Use -Demo or -DemoOff, not both."; exit 2 }
# Compose lets a shell variable override the env file, and this repo's other scripts read some of the same names
# (DATA_DIR). safepassage.env must decide, so they are set aside while this runs.
$setAside = @{}
foreach ($name in (Read-EnvFile $template).Keys) {
    if (Test-Path "env:$name") { $setAside[$name] = (Get-Item "env:$name").Value; Remove-Item "env:$name" }
}
$env:ENV_FILE = $envFile
$mutex = New-Object System.Threading.Mutex($false, "Local\SafePassageLauncher")
$locked = $false
$code = 0
# Windows PowerShell puts a byte-order mark in front of piped text when the console uses UTF-8, and the router
# rejects that as bad JSON. Use UTF-8 without the mark while this runs.
$inputEncoding = $null
try { $inputEncoding = [Console]::InputEncoding; [Console]::InputEncoding = $utf8 } catch {}
try {
    if ($Action -ne "status") {
        try { $locked = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { Fail "Another start or stop of SafePassage is already running in another window." }
    }
    switch ($Action) {
        "start" { Start-Stack }
        "stop" { Stop-Stack }
        "status" { Show-Status }
    }
} catch {
    Write-Host ""
    Write-Host "FAILED while: $script:step" -ForegroundColor Red
    Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
    if (-not ($_.Exception -is [LaunchError])) { Write-Host $_.ScriptStackTrace }
    $commit = Get-FreeCommitGB
    if ($null -ne $commit -and $commit -lt 1) {
        Warn "Windows has only $commit GB of memory left to give out, so programs (Docker included) may be failing for that reason. Close large programs and run the same command again."
    }
    Show-VmCrash $started
    Save-FailureLog
    Say ""
    Say "The application is NOT ready. Fix the cause and run the same command again; finished steps are not repeated."
    Say "Help: 'Troubleshooting' in README.md."
    $code = 1
} finally {
    $env:ENV_FILE = $null; $env:REFRESH_MAP = $null; $env:ROUTER_RUNNING = $null
    foreach ($name in $setAside.Keys) { Set-Item "env:$name" $setAside[$name] }
    if ($inputEncoding) { try { [Console]::InputEncoding = $inputEncoding } catch {} }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
exit $code
