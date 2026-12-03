# Repară sincronizarea orei în Windows (o singură dată, ca administrator).
#
# Cauza găsită: politica HKLM\SOFTWARE\Policies\Microsoft\W32Time\Parameters
# are NtpServer = ",0x1" (server gol) => Windows nu se mai sincronizează și
# folosește doar ceasul plăcii de bază („Local CMOS Clock”), care o ia înainte.
# Codurile 2FA (și alte verificări) depind de ora exactă.
#
# Rulare: clic dreapta pe PowerShell → Executare ca administrator, apoi:
#   powershell -ExecutionPolicy Bypass -File "C:\Users\kappa\Desktop\programare\Notite\windows_autotype\repara_ceasul.ps1"

#Requires -RunAsAdministrator

$servere = 'time.windows.com,0x9 ro.pool.ntp.org,0x9 time.google.com,0x9'

# 1. politica cu serverul gol: servere reale
$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\W32Time\Parameters'
if (Test-Path $pol) {
    Set-ItemProperty -Path $pol -Name NtpServer -Value $servere
    Set-ItemProperty -Path $pol -Name Type -Value 'NTP'
    Write-Host 'Politica de oră: servere setate.'
}

# 2. serviciul de oră: pornește singur și se sincronizează din oră în oră
Set-Service -Name w32time -StartupType Automatic
w32tm /config /manualpeerlist:"$servere" /syncfromflags:manual /update | Out-Null
$ntp = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\TimeProviders\NtpClient'
Set-ItemProperty -Path $ntp -Name SpecialPollInterval -Value 3600 -Type DWord
Restart-Service w32time
Start-Sleep -Seconds 3

# 3. sincronizare acum
w32tm /resync /force
Start-Sleep -Seconds 2
Write-Host ''
Write-Host 'Sursa orei acum:'
w32tm /query /source
w32tm /query /status | Select-String 'Last Successful Sync Time|Ultima sincronizare|Source|Sursa'
Write-Host ''
Write-Host 'Gata. Dacă sursa e un server (nu „Local CMOS Clock”), ceasul e reparat.'
