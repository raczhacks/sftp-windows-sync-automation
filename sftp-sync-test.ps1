<#
.SYNOPSIS
    TEST SCRIPT - Syncs CSV files from a Linux SFTP server to a Windows
    destination, archiving originals on the Linux side after a successful
    copy. Points to test folders only.

.DESCRIPTION
    Runs a full pre-flight validation (WinSCP assembly present, SSH key
    present, log/destination folders exist, placeholders replaced) before
    opening any connection. Uses the WinSCP .NET assembly directly (not
    the CLI) for full object-level control over the transfer. Each file
    is only archived on the source after its copy succeeds - a failed
    transfer leaves the original file in place rather than risking loss.
    Finishes by emailing an HTML-formatted summary built from the tail of
    that run's log file.

.NOTES
    Author: Daniel Racz
    This is the TEST version - intended to validate transfer logic safely
    before promoting to a scheduled production job. No production folders
    are referenced. Email notification in this version targets a test
    recipient only.

.PLACEHOLDERS
    SFTP_HOST            - Linux server hostname or IP address
    SFTP_USER             - SFTP service account username (e.g. svc_sftp)
    PPK_PATH               - Full path to private key file
    HOST_KEY_FINGERPRINT   - SSH host key fingerprint from WinSCP
    LOG_PATH                - Full path to log folder
    SMTP_SERVER              - SMTP relay address
    EMAIL_FROM                - Sender address
    EMAIL_TO_TEST               - Test recipient address (Phase 4 only)
#>

# ==============================================================================# sftp-sync-test.ps1
# Purpose : TEST SCRIPT - Copy CSV files from Linux SFTP server to Windows
# destination, then archive originals on Linux.
# Points to TEST folders only. No production folders are touched.
# Schedule : Run manually during testing phase only
# Email : Email notification not included in test script
# ==============================================================================

# -- Configuration -------------------------------------------------------------
$winscpDllPath = "C:\Program Files (x86)\WinSCP\WinSCPnet.dll"
$sftpHost = "SFTP_HOST"
$sftpPort = 22
$sftpUser = "SFTP_USER"
$sshKeyPath = "PPK_PATH"
$sshHostKeyFingerprint = "HOST_KEY_FINGERPRINT"

# -- Test Folder Mapping -------------------------------------------------------
# Array design allows multiple source/archive/destination sets to be added
# without changing any logic below - just add another hashtable here.
$testMappings = @(
    @{
        RemoteSource  = "/home/path/path/path/path/"
        RemoteArchive = "/path/path/path/Archive/"
        LocalDest     = "C:\Data\Test\"
    }
)

# -- Logging -------------------------------------------------------------------
$logDir = "LOG_PATH"
$logFile = "$logDir\sftp-sync-test-$(Get-Date -Format 'yyyy-MM-dd_HH-mm').log"

# -- Counters ------------------------------------------------------------------
$totalCopied = 0
$totalArchived = 0
$totalErrors = 0
$totalSkipped = 0

# ==============================================================================
# FUNCTIONS
# ==============================================================================

function Write-Log {
    param([string]$level, [string]$message)
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | [TEST] | $level | $message"
    Add-Content -Path $logFile -Value $entry
    switch ($level) {
        "INFO" { Write-Host $entry -ForegroundColor Cyan }
        "COPIED" { Write-Host $entry -ForegroundColor Green }
        "ARCHIVED" { Write-Host $entry -ForegroundColor Green }
        "SKIPPED" { Write-Host $entry -ForegroundColor Yellow }
        "ERROR" { Write-Host $entry -ForegroundColor Red }
        "FATAL" { Write-Host $entry -ForegroundColor Red }
        "PASS" { Write-Host $entry -ForegroundColor Green }
        "FAIL" { Write-Host $entry -ForegroundColor Red }
        default { Write-Host $entry }
    }
}

function Write-LogSeparator {
    $line = "=" * 80
    Add-Content -Path $logFile -Value $line
    Write-Host $line -ForegroundColor DarkGray
}

# ==============================================================================
# PRE-FLIGHT CHECKS
# ==============================================================================

Write-LogSeparator
Write-Log "INFO" "SFTP SYNC TEST SCRIPT STARTED"
Write-Log "INFO" "Run time: $(Get-Date -Format 'dddd, MMMM dd yyyy HH:mm:ss')"
Write-LogSeparator
Write-Log "INFO" "Running pre-flight checks..."

$preFlightPassed = $true

if (Test-Path $winscpDllPath) {
    Write-Log "PASS" "WinSCP .NET assembly found at $winscpDllPath"
} else {
    Write-Log "FAIL" "WinSCP .NET assembly NOT found at $winscpDllPath - is WinSCP installed?"
    $preFlightPassed = $false
}

if (Test-Path $sshKeyPath) {
    Write-Log "PASS" "Private key file found at $sshKeyPath"
} else {
    Write-Log "FAIL" "Private key file NOT found at $sshKeyPath"
    $preFlightPassed = $false
}

if (-not (Test-Path $logDir)) {
    try {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        Write-Log "PASS" "Log directory created at $logDir"
    } catch {
        Write-Log "FAIL" "Could not create log directory at $logDir - $($_.Exception.Message)"
        $preFlightPassed = $false
    }
} else {
    Write-Log "PASS" "Log directory exists at $logDir"
}

foreach ($map in $testMappings) {
    if (Test-Path $map.LocalDest) {
        Write-Log "PASS" "Local destination folder exists: $($map.LocalDest)"
    } else {
        Write-Log "INFO" "Local destination folder not found - creating: $($map.LocalDest)"
        try {
            New-Item -ItemType Directory -Path $map.LocalDest -Force | Out-Null
            Write-Log "PASS" "Local destination folder created: $($map.LocalDest)"
        } catch {
            Write-Log "FAIL" "Could not create local destination folder: $($map.LocalDest) - $($_.Exception.Message)"
            $preFlightPassed = $false
        }
    }
}

if ($sftpHost -eq "SFTP_HOST" -or
    $sftpUser -eq "SFTP_USER" -or
    $sshKeyPath -eq "PPK_PATH" -or
    $sshHostKeyFingerprint -eq "HOST_KEY_FINGERPRINT" -or
    $logDir -eq "LOG_PATH") {
    Write-Log "FAIL" "One or more placeholders have not been replaced - update SFTP_HOST, SFTP_USER, PPK_PATH, HOST_KEY_FINGERPRINT, LOG_PATH before running"
    $preFlightPassed = $false
}

if (-not $preFlightPassed) {
    Write-LogSeparator
    Write-Log "FATAL" "PRE-FLIGHT CHECKS FAILED - Script aborted. Review the errors above and re-run."
    Write-LogSeparator
    exit 1
}

Write-Log "INFO" "All pre-flight checks passed - proceeding with SFTP session"
Write-LogSeparator

# ==============================================================================
# SFTP SESSION
# ==============================================================================

try {
    Add-Type -Path $winscpDllPath

    $sessionOptions = New-Object WinSCP.SessionOptions -Property @{
        Protocol = [WinSCP.Protocol]::Sftp
        HostName = $sftpHost
        PortNumber = $sftpPort
        UserName = $sftpUser
        SshPrivateKeyPath = $sshKeyPath
        SshHostKeyFingerprint = $sshHostKeyFingerprint
    }

    $session = New-Object WinSCP.Session

    Write-Log "INFO" "Connecting to $sftpHost as $sftpUser..."
    $session.Open($sessionOptions)
    Write-Log "INFO" "Connected successfully"
    Write-LogSeparator

    foreach ($map in $testMappings) {

        Write-Log "INFO" "Processing source folder : $($map.RemoteSource)"
        Write-Log "INFO" "Archive folder : $($map.RemoteArchive)"
        Write-Log "INFO" "Local destination : $($map.LocalDest)"

        if (-not $session.FileExists($map.RemoteSource)) {
            Write-Log "ERROR" "Remote source folder does not exist: $($map.RemoteSource)"
            $totalErrors++
            continue
        }

        if (-not $session.FileExists($map.RemoteArchive)) {
            Write-Log "ERROR" "Remote archive folder does not exist: $($map.RemoteArchive)"
            $totalErrors++
            continue
        }

        $files = $session.ListDirectory($map.RemoteSource).Files |
            Where-Object { (-not $_.IsDirectory) -and ($_.Name -like "*.csv") }

        if ($files.Count -eq 0) {
            Write-Log "SKIPPED" "No CSV files found in $($map.RemoteSource)"
            $totalSkipped++
            continue
        }

        Write-Log "INFO" "Found $($files.Count) CSV file(s) in $($map.RemoteSource)"

        foreach ($file in $files) {
            $remotePath = "$($map.RemoteSource)$($file.Name)"
            $localPath = "$($map.LocalDest)$($file.Name)"
            $archivePath = "$($map.RemoteArchive)$($file.Name)"

            try {
                # Step 1 - Copy file from Linux to Windows
                Write-Log "INFO" "Copying: $($file.Name)"
                $transferResult = $session.GetFiles($remotePath, $localPath)
                $transferResult.Check()
                $totalCopied++
                Write-Log "COPIED" "SUCCESS | $($file.Name) | $($map.RemoteSource) -> $($map.LocalDest)"

                # Step 2 - Archive original on Linux (only runs if copy succeeded)
                $session.MoveFile($remotePath, $archivePath)
                $totalArchived++
                Write-Log "ARCHIVED" "SUCCESS | $($file.Name) | $($map.RemoteSource) -> $($map.RemoteArchive)"

            } catch {
                $totalErrors++
                Write-Log "ERROR" "FAILED | $($file.Name) | $($_.Exception.Message)"
                Write-Log "INFO" "File left in source folder due to error: $($file.Name)"
            }
        }

        Write-LogSeparator
    }

} catch {
    Write-Log "FATAL" "SFTP session error - $($_.Exception.Message)"
    $totalErrors++
} finally {
    if ($session) {
        $session.Dispose()
        Write-Log "INFO" "SFTP session closed"
    }
}

# ==============================================================================
# SUMMARY
# ==============================================================================

Write-LogSeparator
Write-Log "INFO" "TEST RUN SUMMARY"
Write-Log "INFO" "Completed : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Log "INFO" "Files copied : $totalCopied"
Write-Log "INFO" "Files archived : $totalArchived"
Write-Log "INFO" "Files skipped : $totalSkipped"
Write-Log "INFO" "Errors : $totalErrors"

if ($totalErrors -eq 0 -and $totalCopied -gt 0) {
    Write-Log "PASS" "TEST RESULT: ALL FILES COPIED AND ARCHIVED SUCCESSFULLY"
} elseif ($totalErrors -eq 0 -and $totalCopied -eq 0) {
    Write-Log "SKIPPED" "TEST RESULT: NO CSV FILES FOUND TO PROCESS"
} else {
    Write-Log "FAIL" "TEST RESULT: COMPLETED WITH $totalErrors ERROR(S) - REVIEW LOG ABOVE"
}

Write-LogSeparator
Write-Log "INFO" "Log file saved to: $logFile"
Write-LogSeparator

# ==============================================================================
# EMAIL NOTIFICATION
# ==============================================================================

$SmtpServer = "SMTP_SERVER"
$SmtpPort = 25
$EmailFrom = "EMAIL_FROM"
$EmailTo = "EMAIL_TO_TEST"
$EmailSubject = "[TEST] SFTP Sync Report"

try {
    $FullLogPath = $logFile
    Write-Log "INFO" "Preparing email notification using $((Get-Item $FullLogPath).Name)"

    # Only include the log content from "TEST RUN SUMMARY" onward, so the
    # email is a concise report rather than the full verbose transfer log
    $LogLines = Get-Content -Path $FullLogPath
    $StartCapturing = $false
    $FilteredLines = [System.Collections.Generic.List[string]]::new()
    foreach ($Line in $LogLines) {
        if ($Line -match "TEST RUN SUMMARY") { $StartCapturing = $true }
        if ($StartCapturing) { $FilteredLines.Add($Line) }
    }
    $LogContent = $FilteredLines -join "`n"

    if ([string]::IsNullOrWhiteSpace($LogContent)) {
        $LogContent = "WARNING: The trigger phrase 'TEST RUN SUMMARY' was not found inside the latest log file. No log data was processed."
    }

    $MailMessage = New-Object System.Net.Mail.MailMessage
    $MailMessage.From = $EmailFrom
    $MailMessage.To.Add($EmailTo)
    $MailMessage.Subject = "$EmailSubject - $((Get-Item $FullLogPath).Name)"
    $MailMessage.IsBodyHtml = $true
    $MailMessage.Body = @"
<html>
<body style="font-family: Arial, sans-serif;">
<h3 style="color: #2c3e50;">SFTP Sync Test Report: <span style="color: #c0392b;">$((Get-Item $FullLogPath).Name)</span></h3>
<p><strong>Last Modified:</strong> $((Get-Item $FullLogPath).LastWriteTime)</p>
<p style="color: #7f8c8d; font-size: 12px;"><i>Showing only content recorded after 'TEST RUN SUMMARY'</i></p>
<hr/>
<pre style="background-color: #f8f9fa; border: 1px solid #e2e8f0; padding: 15px; font-family: 'Courier New', monospace; font-size: 13px; color: #2d3748; overflow-x: auto; white-space: pre-wrap;">$LogContent</pre>
</body>
</html>
"@

    $SmtpClient = New-Object System.Net.Mail.SmtpClient($SmtpServer, $SmtpPort)
    $SmtpClient.Send($MailMessage)
    Write-Log "PASS" "Email notification sent successfully to $EmailTo"

} catch {
    Write-Log "ERROR" "Failed to send email notification - $($_.Exception.Message)"
} finally {
    if ($MailMessage) { $MailMessage.Dispose() }
    if ($SmtpClient) { $SmtpClient.Dispose() }
}

Write-LogSeparator
