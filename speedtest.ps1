#requires -Version 5.1

<#
.SYNOPSIS
    Internet Speed Test PRO

.DESCRIPTION
    - Installs Ookla Speedtest CLI if missing
    - Tests ping, jitter, download and upload
    - Tests packet loss
    - Runs connection stability test
    - Optionally downloads a 100 MB test file
    - Saves results to TXT and CSV

.NOTES
    Author: Pawel Nowakowski
    Compatible with Windows PowerShell 5.1
#>

$ErrorActionPreference = "Stop"

# ============================================================
# CONFIGURATION
# ============================================================

$ToolDir = Join-Path $env:LOCALAPPDATA "SpeedtestCLI"
$SpeedtestExe = Join-Path $ToolDir "speedtest.exe"

$ZipPath = Join-Path $env:TEMP "ookla_speedtest.zip"
$TestFilePath = Join-Path $env:TEMP "speedtest_100MB.zip"

$LogTxt = Join-Path $ToolDir "speedtest_log.txt"
$LogCsv = Join-Path $ToolDir "speedtest_log.csv"

$SpeedtestDownloadUrl = "https://install.speedtest.net/app/cli/ookla-speedtest-1.2.0-win64.zip"
$TestFileUrl = "http://ipv4.download.thinkbroadband.com/100MB.zip"

$PingTarget = "8.8.8.8"
$PacketLossCount = 20
$StabilityCount = 30
$StabilityDelayMilliseconds = 300

# ============================================================
# INITIAL SETUP
# ============================================================

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not (Test-Path $ToolDir)) {
    New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
}

# ============================================================
# FUNCTIONS
# ============================================================

function Write-Section {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title
    )

    Write-Host ""
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

function Format-Number {
    param(
        [AllowNull()]
        [object]$Value,
        [int]$Decimals = 2
    )

    if ($null -eq $Value) {
        return "0.00"
    }

    try {
        $Number = [double]$Value

        if ($Decimals -eq 0) {
            return "{0:F0}" -f $Number
        }

        if ($Decimals -eq 1) {
            return "{0:F1}" -f $Number
        }

        if ($Decimals -eq 3) {
            return "{0:F3}" -f $Number
        }

        return "{0:F2}" -f $Number
    }
    catch {
        return "0.00"
    }
}

function Draw-Bar {
    param(
        [double]$Value,
        [double]$Scale = 20,
        [int]$MaximumBars = 60
    )

    if ($Value -le 0) {
        return "-"
    }

    $BarCount = $Value / $Scale

    if ($BarCount -lt 1) {
        $BarCount = 1
    }

    if ($BarCount -gt $MaximumBars) {
        $BarCount = $MaximumBars
    }

    return "#" * $BarCount
}

function Test-SpeedtestCLI {
    if (-not (Test-Path $SpeedtestExe)) {
        return $false
    }

    try {
        $Output = & $SpeedtestExe --version 2>$null
        $ExitCode = $LASTEXITCODE
        $Text = $Output -join "`r`n"

        if ($ExitCode -eq 0 -and $Text.Trim().Length -gt 0) {
            return $true
        }
    }
    catch {
        return $false
    }

    return $false
}

function Install-SpeedtestCLI {
    Write-Section "Speedtest CLI"

    if (Test-SpeedtestCLI) {
        $Version = & $SpeedtestExe --version 2>$null |
            Select-Object -First 1

        Write-Host "Speedtest CLI is already installed — shocking, I know." -ForegroundColor Green
        Write-Host "Version: $Version"

        return $true
    }

    Write-Host "Speedtest CLI not found. The investigation begins." -ForegroundColor Yellow
    Write-Host "Downloading the official Ookla package. Please contain your excitement..." -ForegroundColor Cyan

    try {
        Remove-Item $ZipPath -Force -ErrorAction SilentlyContinue

        Invoke-WebRequest `
            -Uri $SpeedtestDownloadUrl `
            -OutFile $ZipPath `
            -UseBasicParsing `
            -ErrorAction Stop

        if (-not (Test-Path $ZipPath)) {
            throw "Failed to download Speedtest CLI archive."
        }

        $ArchiveSize = (Get-Item $ZipPath).Length

        if ($ArchiveSize -lt 10240) {
            throw "Downloaded archive is too small: $ArchiveSize bytes."
        }

        Write-Host "Downloaded: $ZipPath"
        Write-Host "Unpacking. Advanced compressed-file operations are underway..." -ForegroundColor Cyan

        Expand-Archive `
            -Path $ZipPath `
            -DestinationPath $ToolDir `
            -Force `
            -ErrorAction Stop

        Remove-Item $ZipPath -Force -ErrorAction SilentlyContinue

        if (-not (Test-Path $SpeedtestExe)) {
            throw "speedtest.exe not found after unpacking."
        }

        if (-not (Test-SpeedtestCLI)) {
            throw "Speedtest CLI unpacked but won't run."
        }

        Write-Host "Speedtest CLI installed. Miracles happen." -ForegroundColor Green

        return $true
    }
    catch {
        Write-Host "Speedtest CLI installation failed. Naturally." -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red

        return $false
    }
}

function Invoke-OoklaTest {
    Write-Section "Full Ookla Speedtest"

    Write-Host "Running the main test. Please enjoy several seconds of suspense..." `
        -ForegroundColor Yellow

    try {
        $RawResult = & $SpeedtestExe `
            --accept-license `
            --accept-gdpr `
            --format=json 2>&1

        $ExitCode = $LASTEXITCODE
        $JsonText = $RawResult -join "`r`n"

        if ($ExitCode -ne 0) {
            throw "Speedtest exited with code $ExitCode. $JsonText"
        }

        if ($JsonText.Trim().Length -eq 0) {
            throw "Speedtest CLI returned no data."
        }

        try {
            $Result = $JsonText | ConvertFrom-Json
        }
        catch {
            throw "Can't parse result as JSON. Output: $JsonText"
        }

        if (
            $null -eq $Result.ping -or
            $null -eq $Result.download -or
            $null -eq $Result.upload
        ) {
            throw "Result missing required fields."
        }

        $PingValue = [double]$Result.ping.latency
        $JitterValue = [double]$Result.ping.jitter

        # Ookla reports bandwidth in bytes per second.
        $DownloadValue = ([double]$Result.download.bandwidth * 8) / 1000000
        $UploadValue = ([double]$Result.upload.bandwidth * 8) / 1000000

        $Ping = Format-Number -Value $PingValue
        $Jitter = Format-Number -Value $JitterValue
        $Download = Format-Number -Value $DownloadValue
        $Upload = Format-Number -Value $UploadValue

        $Server = [string]$Result.server.name
        $Location = [string]$Result.server.location
        $Country = [string]$Result.server.country
        $ISP = [string]$Result.isp
        $ExternalIP = [string]$Result.interface.externalIp
        $ResultURL = [string]$Result.result.url

        Write-Host ""
        Write-Host "Ping:        $Ping ms"
        Write-Host "Jitter:      $Jitter ms"
        Write-Host "Download:    $Download Mbps" -ForegroundColor Green
        Write-Host "Upload:      $Upload Mbps" -ForegroundColor Green
        Write-Host "Server:      $Server"
        Write-Host "Location:    $Location, $Country"
        Write-Host "ISP:         $ISP"
        Write-Host "External IP: $ExternalIP"

        if ($ResultURL.Trim().Length -gt 0) {
            Write-Host "Result URL:  $ResultURL"
        }

        return [PSCustomObject]@{
            PingValue      = $PingValue
            JitterValue    = $JitterValue
            DownloadValue  = $DownloadValue
            UploadValue    = $UploadValue
            Ping           = $Ping
            Jitter         = $Jitter
            Download       = $Download
            Upload         = $Upload
            Server         = $Server
            Location       = $Location
            Country        = $Country
            ISP            = $ISP
            ExternalIP     = $ExternalIP
            ResultURL      = $ResultURL
        }
    }
    catch {
        Write-Host "Ookla test failed. The internet declined to comment." -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red

        return $null
    }
}

function Invoke-PacketLossTest {
    Write-Section "Packet Loss Test"

    Write-Host "Sending $PacketLossCount packets to $PingTarget..." `
        -ForegroundColor Yellow

    $Received = 0

    for ($Index = 1; $Index -le $PacketLossCount; $Index++) {
        try {
            $Success = Test-Connection `
                -ComputerName $PingTarget `
                -Count 1 `
                -Quiet `
                -ErrorAction SilentlyContinue

            if ($Success) {
                $Received++

                Write-Host "Packet $Index/$PacketLossCount : OK" `
                    -ForegroundColor Green
            }
            else {
                Write-Host "Packet $Index/$PacketLossCount : LOST" `
                    -ForegroundColor Red
            }
        }
        catch {
            Write-Host "Packet $Index/$PacketLossCount : ERROR" `
                -ForegroundColor Red
        }
    }

    $Lost = $PacketLossCount - $Received
    $LossValue = ($Lost / $PacketLossCount) * 100
    $LossPercent = Format-Number -Value $LossValue

    Write-Host ""
    Write-Host "Sent:        $PacketLossCount"
    Write-Host "Received:    $Received"
    Write-Host "Lost:        $Lost"

    if ($LossValue -eq 0) {
        Write-Host "Packet loss: $LossPercent %" -ForegroundColor Green
    }
    elseif ($LossValue -le 2) {
        Write-Host "Packet loss: $LossPercent %" -ForegroundColor Yellow
    }
    else {
        Write-Host "Packet loss: $LossPercent %" -ForegroundColor Red
    }

    return [PSCustomObject]@{
        Sent              = $PacketLossCount
        Received          = $Received
        Lost              = $Lost
        LossValue         = $LossValue
        LossPercent       = $LossPercent
    }
}

function Invoke-DownloadTest {
    Write-Section "100 MB download test"

    Write-Host "Downloading 100 MB because one speed test was clearly not enough..." -ForegroundColor Yellow
    Write-Host "URL: $TestFileUrl"

    Remove-Item $TestFilePath -Force -ErrorAction SilentlyContinue

    try {
        $StartTime = Get-Date

        Invoke-WebRequest `
            -Uri $TestFileUrl `
            -OutFile $TestFilePath `
            -UseBasicParsing `
            -ErrorAction Stop

        $EndTime = Get-Date

        if (-not (Test-Path $TestFilePath)) {
            throw "Test file was not saved."
        }

        $FileSizeBytes = (Get-Item $TestFilePath).Length
        $SecondsValue = ($EndTime - $StartTime).TotalSeconds

        if ($FileSizeBytes -le 0) {
            throw "Downloaded file size is 0 bytes."
        }

        if ($SecondsValue -le 0) {
            throw "Invalid download time."
        }

        $FileSizeValue = $FileSizeBytes / 1MB
        $SpeedValue = ($FileSizeBytes * 8) / $SecondsValue / 1000000

        $FileSizeMB = Format-Number -Value $FileSizeValue
        $Seconds = Format-Number -Value $SecondsValue
        $DownloadMbps = Format-Number -Value $SpeedValue

        Write-Host ""
        Write-Host "Downloaded:        $FileSizeMB MB"
        Write-Host "Time:              $Seconds s"
        Write-Host "Average speed:     $DownloadMbps Mbps" `
            -ForegroundColor Green

        return [PSCustomObject]@{
            Status        = "Success"
            FileSizeMB    = $FileSizeMB
            Seconds       = $Seconds
            DownloadMbps  = $DownloadMbps
        }
    }
    catch {
        Write-Host "Download test failed. The file chose freedom." -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red

        return [PSCustomObject]@{
            Status        = "Failed"
            FileSizeMB    = "0.00"
            Seconds       = "0.00"
            DownloadMbps  = "0.00"
        }
    }
    finally {
        Remove-Item $TestFilePath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-StabilityTest {
    Write-Section "Connection stability test"

    Write-Host "Performing $StabilityCount pings to $PingTarget..." `
        -ForegroundColor Yellow

    $SuccessfulPings = @()
    $FailedPings = 0

    for ($Index = 1; $Index -le $StabilityCount; $Index++) {
        try {
            $Reply = Test-Connection `
                -ComputerName $PingTarget `
                -Count 1 `
                -ErrorAction SilentlyContinue |
                Select-Object -First 1

            if ($Reply) {
                $Latency = $null

                if ($Reply.PSObject.Properties.Name -contains "ResponseTime") {
                    $Latency = [double]$Reply.ResponseTime
                }
                elseif ($Reply.PSObject.Properties.Name -contains "Latency") {
                    $Latency = [double]$Reply.Latency
                }

                if ($null -ne $Latency) {
                    $SuccessfulPings += $Latency

                    Write-Host "Ping $Index/$StabilityCount : $Latency ms"
                }
                else {
                    $FailedPings++

                    Write-Host "Ping $Index/$StabilityCount : NO VALUE" `
                        -ForegroundColor Red
                }
            }
            else {
                $FailedPings++

                Write-Host "Ping $Index/$StabilityCount : TIMEOUT" `
                    -ForegroundColor Red
            }
        }
        catch {
            $FailedPings++

            Write-Host "Ping $Index/$StabilityCount : ERROR" `
                -ForegroundColor Red
        }

        Start-Sleep -Milliseconds $StabilityDelayMilliseconds
    }

    if ($SuccessfulPings.Count -gt 0) {
        $Statistics = $SuccessfulPings |
            Measure-Object -Minimum -Maximum -Average

        $AverageValue = [double]$Statistics.Average
        $MinimumValue = [double]$Statistics.Minimum
        $MaximumValue = [double]$Statistics.Maximum

        $Average = Format-Number -Value $AverageValue
        $Minimum = Format-Number -Value $MinimumValue
        $Maximum = Format-Number -Value $MaximumValue

        # Jitter approximation based on average change
        # between consecutive ping results.
        $Differences = @()

        if ($SuccessfulPings.Count -gt 1) {
            for ($Index = 1; $Index -lt $SuccessfulPings.Count; $Index++) {
                $Difference = $SuccessfulPings[$Index] - $SuccessfulPings[$Index - 1]

                if ($Difference -lt 0) {
                    $Difference = 0 - $Difference
                }

                $Differences += $Difference
            }
        }

        if ($Differences.Count -gt 0) {
            $AverageVariationValue = (
                $Differences |
                Measure-Object -Average
            ).Average
        }
        else {
            $AverageVariationValue = 0
        }

        $AverageVariation = Format-Number -Value $AverageVariationValue
    }
    else {
        $AverageValue = 0
        $MinimumValue = 0
        $MaximumValue = 0
        $AverageVariationValue = 0

        $Average = "0.00"
        $Minimum = "0.00"
        $Maximum = "0.00"
        $AverageVariation = "0.00"
    }

    Write-Host ""
    Write-Host "Successful pings:  $($SuccessfulPings.Count)"
    Write-Host "Failed pings:      $FailedPings"
    Write-Host "Minimum ping:      $Minimum ms"
    Write-Host "Maximum ping:      $Maximum ms"
    Write-Host "Average ping:      $Average ms"
    Write-Host "Average variation: $AverageVariation ms"

    return [PSCustomObject]@{
        SuccessfulPings       = $SuccessfulPings.Count
        FailedPings           = $FailedPings
        MinimumValue          = $MinimumValue
        MaximumValue          = $MaximumValue
        AverageValue          = $AverageValue
        AverageVariationValue = $AverageVariationValue
        Minimum               = $Minimum
        Maximum               = $Maximum
        Average               = $Average
        AverageVariation      = $AverageVariation
    }
}

function Show-Assessment {
    param(
        [PSCustomObject]$Speedtest,
        [PSCustomObject]$PacketLoss,
        [PSCustomObject]$Stability
    )

    Write-Section "Connection assessment"

    $Warnings = @()

    if ($PacketLoss.LossValue -gt 0) {
        $Warnings += "Packet loss: $($PacketLoss.LossPercent)%."
    }

    if ($Speedtest.PingValue -gt 100) {
        $Warnings += "Very high ping: $($Speedtest.Ping) ms."
    }
    elseif ($Speedtest.PingValue -gt 50) {
        $Warnings += "Elevated ping: $($Speedtest.Ping) ms."
    }

    if ($Speedtest.JitterValue -gt 30) {
        $Warnings += "Very high jitter: $($Speedtest.Jitter) ms."
    }
    elseif ($Speedtest.JitterValue -gt 15) {
        $Warnings += "Elevated jitter: $($Speedtest.Jitter) ms."
    }

    if ($Stability.FailedPings -gt 0) {
        $Warnings += "Failed pings: $($Stability.FailedPings)."
    }

    if ($Stability.AverageVariationValue -gt 20) {
        $Warnings += "Unstable latency: $($Stability.AverageVariation) ms."
    }

    if ($Warnings.Count -eq 0) {
        Write-Host "Connection looks stable. Internet still exists. Excellent." -ForegroundColor Green
    }
    else {
        Write-Host "Potential issues detected. The network has chosen chaos:" -ForegroundColor Yellow

        foreach ($Warning in $Warnings) {
            Write-Host " - $Warning" -ForegroundColor Yellow
        }
    }
}

function Save-Results {
    param(
        [PSCustomObject]$Speedtest,
        [PSCustomObject]$PacketLoss,
        [PSCustomObject]$DownloadTest,
        [PSCustomObject]$Stability
    )

    Write-Section "Saving results"

    try {
        $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

        $TextEntry = @"
============================================================
INTERNET SPEED TEST PRO

Timestamp: $Timestamp
Computer: $env:COMPUTERNAME
User: $env:USERNAME

OOKLA SPEEDTEST
Ping: $($Speedtest.Ping) ms
Jitter: $($Speedtest.Jitter) ms
Download: $($Speedtest.Download) Mbps
Upload: $($Speedtest.Upload) Mbps
Server: $($Speedtest.Server)
Location: $($Speedtest.Location)
Country: $($Speedtest.Country)
ISP: $($Speedtest.ISP)
External IP: $($Speedtest.ExternalIP)
Result URL: $($Speedtest.ResultURL)

PACKET LOSS
Sent: $($PacketLoss.Sent)
Received: $($PacketLoss.Received)
Lost: $($PacketLoss.Lost)
Packet loss: $($PacketLoss.LossPercent) %

100 MB DOWNLOAD TEST
Status: $($DownloadTest.Status)
File size: $($DownloadTest.FileSizeMB) MB
Time: $($DownloadTest.Seconds) seconds
Speed: $($DownloadTest.DownloadMbps) Mbps

STABILITY TEST
Successful pings: $($Stability.SuccessfulPings)
Failed pings: $($Stability.FailedPings)
Minimum: $($Stability.Minimum) ms
Maximum: $($Stability.Maximum) ms
Average: $($Stability.Average) ms
Average variation: $($Stability.AverageVariation) ms
============================================================

"@

        Add-Content `
            -Path $LogTxt `
            -Value $TextEntry `
            -Encoding UTF8 `
            -ErrorAction Stop

        $CsvEntry = [PSCustomObject]@{
            Timestamp                  = $Timestamp
            Computer                   = $env:COMPUTERNAME
            User                       = $env:USERNAME
            PingMs                     = $Speedtest.Ping
            JitterMs                   = $Speedtest.Jitter
            DownloadMbps               = $Speedtest.Download
            UploadMbps                 = $Speedtest.Upload
            PacketLossPercent          = $PacketLoss.LossPercent
            Download100MBMbps          = $DownloadTest.DownloadMbps
            Download100MBSeconds       = $DownloadTest.Seconds
            StabilityAverageMs         = $Stability.Average
            StabilityMinimumMs         = $Stability.Minimum
            StabilityMaximumMs         = $Stability.Maximum
            StabilityAverageVariation  = $Stability.AverageVariation
            FailedPings                = $Stability.FailedPings
            Server                     = $Speedtest.Server
            Location                   = $Speedtest.Location
            Country                    = $Speedtest.Country
            ISP                        = $Speedtest.ISP
            ExternalIP                 = $Speedtest.ExternalIP
            ResultURL                  = $Speedtest.ResultURL
        }

        if (Test-Path $LogCsv) {
            $CsvEntry |
                Export-Csv `
                    -Path $LogCsv `
                    -NoTypeInformation `
                    -Encoding UTF8 `
                    -Append `
                    -ErrorAction Stop
        }
        else {
            $CsvEntry |
                Export-Csv `
                    -Path $LogCsv `
                    -NoTypeInformation `
                    -Encoding UTF8 `
                    -ErrorAction Stop
        }

        Write-Host "TXT: $LogTxt" -ForegroundColor Green
        Write-Host "CSV: $LogCsv" -ForegroundColor Green
    }
    catch {
        Write-Host "Failed to save results. Even the logs have given up." -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
}

# ============================================================
# MAIN
# ============================================================

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " Internet Speed Test PRO" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan

try {
    if (-not (Install-SpeedtestCLI)) {
        throw "Cannot continue without Speedtest CLI."
    }

    $SpeedtestResult = Invoke-OoklaTest

    if ($null -eq $SpeedtestResult) {
        throw "Main Speedtest failed."
    }

    $PacketLossResult = Invoke-PacketLossTest
    $DownloadResult = Invoke-DownloadTest
    $StabilityResult = Invoke-StabilityTest

    Write-Section "ASCII speed chart"

    Write-Host "Download: $(Draw-Bar -Value $SpeedtestResult.DownloadValue)"
    Write-Host "Upload:   $(Draw-Bar -Value $SpeedtestResult.UploadValue)"

    Write-Host ""
    Write-Host "Each # represents ~20 Mbps." `
        -ForegroundColor DarkGray

    Show-Assessment `
        -Speedtest $SpeedtestResult `
        -PacketLoss $PacketLossResult `
        -Stability $StabilityResult

    Save-Results `
        -Speedtest $SpeedtestResult `
        -PacketLoss $PacketLossResult `
        -DownloadTest $DownloadResult `
        -Stability $StabilityResult

    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Green
    Write-Host " TEST COMPLETED SUCCESSFULLY" -ForegroundColor Green
    Write-Host "==========================================" -ForegroundColor Green
}
catch {
    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Red
    Write-Host " TEST COMPLETED WITH ERRORS" -ForegroundColor Red
    Write-Host "==========================================" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
}
finally {
    Remove-Item $ZipPath -Force -ErrorAction SilentlyContinue
    Remove-Item $TestFilePath -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "Press Enter to exit, assuming the keyboard still works..." -ForegroundColor Cyan
Read-Host | Out-Null

