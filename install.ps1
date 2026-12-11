# em installer for Windows
#
# Option A — download from GitLab (private, token required):
#   $env:GITLAB_TOKEN="<your-token>"; irm https://gitlab.vinova.sg/vinova/project-bedrock-aws/eath-mind/-/raw/main/install.ps1 | iex
#
# Option B — download from GitHub (public):
#   irm https://raw.githubusercontent.com/dinhanhtu/em-releases/main/install.ps1 | iex
#
# Option C — local install (place em.exe next to this script, then run it):
#   powershell -ExecutionPolicy Bypass -File install.ps1
#
# Option D — a machine running `em master` (e.g. via Cloudflare tunnel):
#   $env:EM_BASE_URL="https://em.example.com"; $env:EM_INSTALL_TOKEN="<token>"
#   irm "$env:EM_BASE_URL/install.ps1" -Headers @{Authorization="Bearer $env:EM_INSTALL_TOKEN"} | iex

$ErrorActionPreference = "Stop"
# Windows PowerShell 5.1: the progress bar makes large downloads very slow, and
# older builds default to TLS protocols GitHub rejects.
$ProgressPreference = "SilentlyContinue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$Repo         = "dinhanhtu/em-releases"
$GitLabHost   = "https://gitlab.vinova.sg"
$GitLabProject = "vinova%2Fproject-bedrock-aws%2Feath-mind"
$Asset        = "em-windows-x64.zip"
$Binary       = "em.exe"
$InstallDir   = if ($env:INSTALL_DIR) { $env:INSTALL_DIR } else { "$env:LOCALAPPDATA\Programs\em" }

$Tmp = New-TemporaryFile | ForEach-Object { $_.FullName + "_dir" }
New-Item -ItemType Directory -Path $Tmp -Force | Out-Null

try {
    $ScriptPath = $MyInvocation.MyCommand.Path
    $LocalBin   = if ($ScriptPath) { Join-Path (Split-Path -Parent $ScriptPath) $Binary } else { $null }

    if ($LocalBin -and (Test-Path $LocalBin)) {
        # ── Option C: local binary next to script ──────────────────────────────
        Write-Host "Found local $Binary — installing from script directory..."
        $BinSrc = $LocalBin

    } elseif ($env:EM_BASE_URL) {
        # ── Option D: em master download ──────────────────────────────────────
        $Base = $env:EM_BASE_URL.TrimEnd('/')
        $headers = @{}
        if ($env:EM_INSTALL_TOKEN) { $headers["Authorization"] = "Bearer $($env:EM_INSTALL_TOKEN)" }
        Write-Host "Downloading em from $Base..."
        Invoke-WebRequest -Uri "$Base/dl/$Asset" -Headers $headers -OutFile "$Tmp\$Asset"

        Write-Host "Extracting..."
        Expand-Archive -Path "$Tmp\$Asset" -DestinationPath $Tmp -Force
        $BinSrc = Get-ChildItem -Path $Tmp -Filter $Binary -Recurse | Select-Object -First 1 -ExpandProperty FullName
        if (-not $BinSrc) { Write-Error "Could not find $Binary in archive."; exit 1 }

    } elseif ($env:GITLAB_TOKEN) {
        # ── Option A: GitLab private download ─────────────────────────────────
        if (-not $env:VERSION) {
            Write-Host "Fetching latest release from GitLab..."
            $headers = @{ "PRIVATE-TOKEN" = $env:GITLAB_TOKEN }
            $releases = Invoke-RestMethod `
                -Uri "$GitLabHost/api/v4/projects/$GitLabProject/releases" `
                -Headers $headers
            $Version = $releases[0].tag_name -replace '^v', ''
            if (-not $Version) {
                Write-Error "Could not retrieve latest version from GitLab."
                exit 1
            }
        } else {
            $Version = $env:VERSION -replace '^v', ''
        }

        $Url = "$GitLabHost/api/v4/projects/$GitLabProject/packages/generic/ai-workspace/$Version/$Asset"
        Write-Host "Downloading em v$Version from GitLab..."
        Invoke-WebRequest -Uri $Url -Headers $headers -OutFile "$Tmp\$Asset"
        $Downloaded = "$Tmp\$Asset"

        Write-Host "Extracting..."
        Expand-Archive -Path $Downloaded -DestinationPath $Tmp -Force
        $BinSrc = Get-ChildItem -Path $Tmp -Filter $Binary -Recurse | Select-Object -First 1 -ExpandProperty FullName
        if (-not $BinSrc) { Write-Error "Could not find $Binary in archive."; exit 1 }

    } else {
        # ── Option B: GitHub public download ──────────────────────────────────
        if (-not $env:VERSION) {
            Write-Host "Fetching latest release from GitHub..."
            $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest"
            $Version = $rel.tag_name
        } else {
            $Version = $env:VERSION
        }

        $Url = "https://github.com/$Repo/releases/download/$Version/$Asset"
        Write-Host "Downloading em $Version from GitHub..."
        Invoke-WebRequest -Uri $Url -OutFile "$Tmp\$Asset"
        $Downloaded = "$Tmp\$Asset"

        # checksums.txt ships with every release; a published hash must match.
        $ckFile = "$Tmp\checksums.txt"
        $Want = $null
        try {
            Invoke-WebRequest -Uri "https://github.com/$Repo/releases/download/$Version/checksums.txt" -OutFile $ckFile -ErrorAction Stop
            $Want = (Get-Content $ckFile | Where-Object { ($_ -split '\s+')[1] -eq $Asset } | ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -First 1)
        } catch {
            Write-Warning "Could not fetch checksums.txt, skipping verification: $_"
        }
        if ($Want) {
            $Got = (Get-FileHash -Path "$Tmp\$Asset" -Algorithm SHA256).Hash
            # A mismatch must abort; -ne is case-insensitive for the hex digest.
            if ($Got -ne $Want) { throw "Checksum mismatch for $Asset" }
            Write-Host "Checksum OK"
        }

        Write-Host "Extracting..."
        Expand-Archive -Path $Downloaded -DestinationPath $Tmp -Force
        $BinSrc = Get-ChildItem -Path $Tmp -Filter $Binary -Recurse | Select-Object -First 1 -ExpandProperty FullName
        if (-not $BinSrc) { Write-Error "Could not find $Binary in archive."; exit 1 }
    }

    # ── Install binary ─────────────────────────────────────────────────────────
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    Copy-Item -Path $BinSrc -Destination (Join-Path $InstallDir $Binary) -Force
    Write-Host "Installed: $InstallDir\$Binary"

    # ── PATH ───────────────────────────────────────────────────────────────────
    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $OnPath = $UserPath -and (($UserPath -split ';') | Where-Object { $_.TrimEnd('\') -eq $InstallDir.TrimEnd('\') })
    if (-not $OnPath) {
        Write-Host "Adding $InstallDir to user PATH..."
        $NewPath = if ($UserPath) { "$UserPath;$InstallDir" } else { $InstallDir }
        [Environment]::SetEnvironmentVariable("Path", $NewPath, "User")
        $env:Path = "$env:Path;$InstallDir"
        Write-Host "Done. New terminals will have em available globally."
    }

    # ── Global registration (skills, agent CLIs, context menu) ─────────────────
    # Same step as install.sh. Running em with no args would instead start the
    # dashboard and never return.
    Write-Host ""
    Write-Host "Running post-install global registration..."
    try {
        Push-Location $HOME
        & (Join-Path $InstallDir $Binary) install --force
        if ($LASTEXITCODE -ne 0) { throw "exit code $LASTEXITCODE" }
    } catch {
        Write-Warning "Post-install registration failed ($_); run: em install --force"
    } finally {
        Pop-Location
    }

    Write-Host ""
    Write-Host "em installed successfully."
    Write-Host "Run: em --version"
    Write-Host ""
    Write-Host "Optional: install system tools for better document conversion quality:"
    Write-Host "  PDF (tables/columns): poppler for Windows"
    Write-Host "    https://github.com/oschwartz10612/poppler-windows/releases"
    Write-Host "    (add bin/ folder to PATH, then 'pdftotext' becomes available)"
    Write-Host "  DOCX (full formatting): pandoc"
    Write-Host "    winget install --id JohnMacFarlane.Pandoc"
    Write-Host "  Without these, em uses built-in extraction (plain text, lower fidelity for complex layouts)."

} finally {
    Remove-Item -Recurse -Force $Tmp -ErrorAction SilentlyContinue
}
