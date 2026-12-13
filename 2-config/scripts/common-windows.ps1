# Runs on BOTH Windows machines (Windows Server + Windows 10), as SYSTEM,
# before the role-specific script. Internet is still open at this point.
$ErrorActionPreference = 'Stop'

# --- Allow ping between team machines (Windows blocks ICMP by default) -------
if (-not (Get-NetFirewallRule -DisplayName 'CTF-Allow-ICMPv4-In' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'CTF-Allow-ICMPv4-In' -Protocol ICMPv4 -IcmpType 8 `
        -Direction Inbound -Action Allow -Profile Any | Out-Null
}

# --- WinRM / PS Remoting configuration ---------------------------------------
Enable-PSRemoting -SkipNetworkProfileCheck -Force
Set-ItemProperty -Path HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0 -Name RestrictReceivingNTLMTraffic -Value 0 -Type DWord
New-ItemProperty -Path HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System -Name LocalAccountTokenFilterPolicy -Value 1 -PropertyType DWord -Force
Set-Item WSMan:\localhost\Service\Auth\Negotiate -Value $true
$c = New-SelfSignedCertificate -DnsName $env:COMPUTERNAME -CertStoreLocation Cert:\LocalMachine\My
Get-ChildItem WSMan:\localhost\Listener | Where-Object { $_.Keys -contains 'Transport=HTTPS' } | Remove-Item -Recurse -Force
New-Item -Path WSMan:\localhost\Listener -Transport HTTPS -Address * -CertificateThumbPrint $c.Thumbprint -Force
New-NetFirewallRule -Name WinRM-HTTPS-In -DisplayName "WinRM HTTPS" -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow -Profile Any -ErrorAction SilentlyContinue
Restart-Service WinRM

Write-Output "Common Windows setup complete on $env:COMPUTERNAME (ping + WinRM HTTPS 5986)"
