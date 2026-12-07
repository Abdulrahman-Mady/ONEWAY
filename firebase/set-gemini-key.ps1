# Stores the Gemini API key as the Firebase secret GEMINI_API_KEY.
# Run it, THEN copy the key in Google AI Studio: the script waits for the
# clipboard to change, so copying this command first cannot break it.
# The key is never shown on screen, and the clipboard is cleared afterwards.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

$before = Get-Clipboard -Raw
Write-Host ''
Write-Host 'Now copy the key in Google AI Studio (copy icon next to "ONEWAY assistant 2")...' -ForegroundColor Cyan
$deadline = (Get-Date).AddMinutes(5)
do {
    Start-Sleep -Milliseconds 500
    $now = Get-Clipboard -Raw
    if ((Get-Date) -gt $deadline) { Write-Host 'Timed out. Run the script again.' -ForegroundColor Red; exit 1 }
} while (-not $now -or $now -eq $before)

$key = $now.Trim()
if ($key -match '\s' -or $key.Length -lt 30) {
    Write-Host 'What was copied does not look like an API key. Run the script again and copy the key.' -ForegroundColor Red
    exit 1
}

$key | firebase functions:secrets:set GEMINI_API_KEY --project oneway-f665d --data-file -
Set-Clipboard -Value ' '
Write-Host 'Done. The key is saved and the clipboard was cleared.' -ForegroundColor Green
