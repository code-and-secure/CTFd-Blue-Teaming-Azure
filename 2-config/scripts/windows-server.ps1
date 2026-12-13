# Extra setup for the Windows SERVER only (common-windows.ps1 with the WinRM setup runs first).
# Add your packages / features / challenge files below.

# --- Examples (uncomment / edit) --------------------------------------------

# Windows features:
# Install-WindowsFeature -Name Web-Server -IncludeManagementTools

# Download and silently install an MSI/EXE:
# $out = "$env:TEMP\tool.msi"
# Invoke-WebRequest -Uri 'https://example.com/tool.msi' -OutFile $out -UseBasicParsing
# Start-Process msiexec.exe -ArgumentList "/i `"$out`" /qn /norestart" -Wait

# Chocolatey (then: choco install -y git 7zip ...):
# Set-ExecutionPolicy Bypass -Scope Process -Force
# [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
# iex ((New-Object Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
# choco install -y git 7zip

Write-Output 'windows-server setup complete'
