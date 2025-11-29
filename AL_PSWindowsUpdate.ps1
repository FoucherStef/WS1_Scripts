<#
.AUTHOR
    Wannes De Boodt - Creator - Omnissa PSO
.DESCRIPTION
    The script installs the required PowerShell modules and installs all available Windows Updates.
	SFO - added return for installed kb, fixed an issue with returned result to WSO
category
defender
security
quality
cumulative
#>

#=============================================================
# Parameters
#=============================================================
$logpath = "C:\ProgramData\AirWatch\UnifiedAgent\Logs"
$logfile = "$logpath\windowsupdates.log"
$regTagPath = "HKLM:\SOFTWARE\Airliquide\Onboarding\WindowsUpdate"

#=============================================================
# Create Log Path
#=============================================================
if (-not (Test-Path $logpath)) {
    New-Item -ItemType Directory -Path $logpath -Force
}

function Write-Log {
    param($msg)
    "$(Get-Date -Format G) - WinSecurityUpdatesOnly - Install: $msg" | Out-File -FilePath $logfile -Append -Force
}

#=============================================================
# Install PSWindowsUpdates
#=============================================================
function Get-PSWinUpdate {
    try {
        Set-ExecutionPolicy bypass -Force -ErrorAction SilentlyContinue
        Write-Log "Installing support modules for Windows Updates"

        $NuGetInstalled = (Get-PackageProvider -ListAvailable | Where-Object Name -eq "NuGet")

        if (-not $NuGetInstalled) {
            Install-PackageProvider -Name NuGet -Force
        }

        Write-Log "Installing PSWindowsUpdate module"
        Install-Module -Name PSWindowsUpdate -Force -ErrorAction Stop

        Import-Module -Name PSWindowsUpdate -Force
        return $true
    }
    catch {
        Write-Log "ERRORMSG: $($_.Exception.Message)"
        Add-RegistryCode -ExitCode 200 -ErrorMessage $_.Exception.Message
        Add-RegistryHistory
        exit 200
    }
}

#=============================================================
# Create Logging Regkey for time
#=============================================================
function Add-RegistryHistory {
    Param(
        [Parameter()] $Result
    )

    try {
        if (!(Test-Path $regTagPath)) {
            New-Item -Path $regTagPath -Force | Out-Null
        }

        $lastExecutionTime = Get-Date -format "MM/dd/yyyy HH:mm"
        Set-ItemProperty -Path $regTagPath -Name "LastExecutionTime" -Value $lastExecutionTime -Force

        # Result is considered successful only if it's exactly $true
        $success = $Result -eq $true

        if ($success) {
            Set-ItemProperty -Path $regTagPath -Name "ExitCode" -Value "0" -Force
            Set-ItemProperty -Path $regTagPath -Name "ErrorMessage" -Value "" -Force
            Write-Log "Successfully installed all available updates"
        }
    }
    catch {
        Write-Log "ERRORMSG: $($_.Exception.Message)"
        Add-RegistryCode -ExitCode 100 -ErrorMessage $_.Exception.Message
        exit 100
    }
}

#=============================================================
# Create Logging Regkey for exit code and error message
#=============================================================
function Add-RegistryCode {
    Param(
        [Parameter(Mandatory=$true)][string] $ExitCode,
        [Parameter()][string] $ErrorMessage
    )

    if (!(Test-Path $regTagPath)) {
        New-Item -Path $regTagPath -Force
    }

    New-ItemProperty -Path $regTagPath -Name "ExitCode" -Value $ExitCode -Force
    New-ItemProperty -Path $regTagPath -Name "ErrorMessage" -Value $ErrorMessage -Force
}

#=============================================================
# Script starts here
#=============================================================
Write-Log "Starting script to retrieve all available Windows Updates"

$Result = Get-PSWinUpdate

Write-Log "Fetching all available updates except drivers and defender definitions"

# capture the update results
$updates = Install-WindowsUpdate -Category security,defender -AcceptAll -IgnoreReboot -Verbose -ErrorAction Stop

# extract KB numbers
$kbList = ($updates | Select-Object -ExpandProperty KB).Where({ $_ }) -join ", "

if ($kbList) {
	Write-Log "Installed: $kbList"
	Write-Output "InstalledKBs=$kbList"
} else {
	Write-Log "No updates were installed"
	Write-Output "No updates were installed"
}

Add-RegistryHistory $Result

exit 0
