# SFTP-to-Windows File Sync Automation

A PowerShell automation that syncs CSV files from a Linux SFTP server to a
Windows destination, archiving originals on the source only after a
successful copy, with full pre-flight validation and an HTML email
summary report.

## What it does

1. **Pre-flight validation** — checks the WinSCP assembly is installed,
   the SSH private key exists, log/destination folders are present (or
   creates them), and that all configuration placeholders have actually
   been replaced. Aborts before connecting if anything fails.
2. **Transfer** — connects via the WinSCP .NET assembly (not the CLI),
   giving full object-level control over the session. Lists CSV files in
   the source folder, copies each to the Windows destination, and only
   archives the original on the Linux side *after* a successful copy —
   a failed transfer leaves the source file in place rather than losing
   or duplicating data.
3. **Reporting** — logs every step with timestamps and severity levels,
   tracks copy/archive/error/skip counters, and emails an HTML-formatted
   summary via SMTP so the outcome of each run — what was copied, what
   was archived, and any errors — can be verified without having to open
   the log file directly.

## Scheduling

Runs fully unattended via Windows Task Scheduler, triggered daily at a
fixed time rather than on demand. The email report closes the loop on
automation without supervision — confirmation that the transfer ran and
what it moved lands in an inbox rather than requiring anyone to check.

## Why

Manually transferring files between Linux and Windows infrastructure
doesn't scale and fails silently under time pressure. This replaces that
with a validated, logged, and reported process, structured so multiple
source/archive/destination mappings can be added later without touching
the transfer logic itself.

## Stack

- **WinSCP .NET assembly** (`WinSCPnet.dll`), loaded directly via
  `Add-Type` for object-level session control
- **PowerShell** for orchestration, validation, and logging
- **SSH key-based authentication** (no passwords in the script)
- **System.Net.Mail** for the HTML summary report

## Security notes

- No credentials are stored in the script — authentication uses an SSH
  private key file referenced by path, with the SSH host key fingerprint
  pinned explicitly (`SshHostKeyFingerprint`) to prevent connecting to an
  unexpected host.
- All environment-specific values (hostnames, paths, SMTP details) are
  placeholders, replaced with real values only in a local, untracked
  configuration — never committed.

## Files

- `sftp-sync-test.ps1` — the full script: pre-flight checks, transfer
  logic, logging, and email reporting

---

*This is the test-phase version of a production automation I built and
maintain professionally — validating transfer logic safely before
promoting it to a scheduled production job. Company-specific hostnames,
paths, and account names have been replaced with generic placeholders.*
