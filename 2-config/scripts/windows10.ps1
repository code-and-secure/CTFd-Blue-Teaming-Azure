# Extra setup for Windows 10 only (common-windows.ps1 with the WinRM setup runs first).
# Add your packages / challenge files below.

# --- Examples ---------------------------------------------------------------
# $out = "$env:TEMP\tool.exe"
# Invoke-WebRequest -Uri 'https://example.com/tool.exe' -OutFile $out -UseBasicParsing
# Start-Process $out -ArgumentList '/S' -Wait

Write-Output 'windows10 setup complete'
