#=============================================================
# Parameters
#=============================================================
$logpath  = "C:\ProgramData\AirWatch\UnifiedAgent\Logs"
$logfile  = "C:\ProgramData\AirWatch\UnifiedAgent\Logs\onboarding.log"
$regTagPath = "HKLM:\SOFTWARE\Airliquide\Onboarding\Wifiswitch"
$TargetSSID = "AirLiquide-Corporate"

#=============================================================
# Create Log Path
#=============================================================
if (-not (Test-Path $logpath)) {
    New-Item -ItemType Directory -Path $logpath -Force | Out-Null
}

function Write-Log {
    param($msg)
    "$(Get-Date -Format G) - Onboarding Workflow - switch network: $msg" |
        Out-File -FilePath $logfile -Append -Force
}

#=============================================================
# Create Reg key
#=============================================================
function Set-Regkey {
	try {
		$Path = "HKLM:\SOFTWARE\Airliquide\Onboarding\Wifiswitch"
		If (!(Test-Path $Path)) {
        	Write-Log "Network Switch Completed"
            Write-Log "Creating Reg Key for network switch completion"
			New-Item -Path $Path -Force | Out-Null
            Write-Log "registry key created successfully."
		}
		try {
			Get-ItemProperty -Path $Path -Name "wifiswitchcompleted" -ErrorAction Stop | Out-Null
		}
		catch [System.Management.Automation.PSArgumentException] {
			New-ItemProperty -Path $Path -Name "wifiswitchcompleted" -Value "Complete" -PropertyType String -Force | Out-Null
		}
        return $true
	}
	catch {
        Write-Log $_.Exception.Message
        $ErrorMessage = $_.Exception.Message
        $ExitCode = 101
        Add-RegistryCode -ExitCode $ExitCode -ErrorMessage $ErrorMessage
        Add-RegistryHistory
        Exit 101
    }
}

#=============================================================
# Helper: Get current Wi-Fi details
#=============================================================
function Get-CurrentWiFi {
    $info = netsh wlan show interfaces 2>$null
    $ssid = $null
    $adapter = $null

    foreach ($line in $info) {
        if ($line -match "^\s*Name\s*:\s*(.+)$") { $adapter = $Matches[1].Trim() }
        if ($line -match "^\s*SSID\s*:\s*(.+)$" -and ($line -notmatch "BSSID")) {
            $ssid = $Matches[1].Trim()
            if ($ssid) { break }
        }
    }

    return [PSCustomObject]@{
        SSID    = $ssid
        Adapter = $adapter
    }
}

#=============================================================
# Helper: Wait for adapter state
#=============================================================
function Wait-ForAdapterUp {
    param($adapterName, $timeoutSeconds = 30)
    Write-Log "Waiting for adapter '$adapterName' to come back up..."
    for ($i = 0; $i -lt $timeoutSeconds; $i++) {
        $adapter = Get-NetAdapter -Name $adapterName -ErrorAction SilentlyContinue
        if ($adapter -and $adapter.Status -eq 'Up') {
            Write-Log "Adapter '$adapterName' is back online after $i seconds."
            return $true
        }
        Start-Sleep -Seconds 2
    }
    Write-Log "Adapter '$adapterName' did not come online within timeout."
    return $false
}

#=============================================================
# Helper: Detect if LAN (Ethernet) has connectivity
#=============================================================
function Is-LANActive {
    $lanAdapter = Get-NetAdapter |
        Where-Object { $_.Status -eq 'Up' -and $_.PhysicalMediaType -like '*802.3*' } |
        Select-Object -First 1

    if (-not $lanAdapter) { return $null }

    # Check for valid IPv4 (exclude APIPA)
    $ip = Get-NetIPAddress -InterfaceIndex $lanAdapter.InterfaceIndex -AddressFamily IPv4 |
        Where-Object { $_.IPAddress -notlike '169.254.*' } |
        Select-Object -First 1

    if ($ip) {
        # Test connectivity to reliable host
        try {
            if (Test-Connection -ComputerName "8.8.8.8" -Count 1 -Quiet -ErrorAction SilentlyContinue) {
                return $lanAdapter
            }
        } catch {
            return $null
        }
    }
    return $null
}

#=============================================================
# Helper: Perform Wi-Fi scan & return SSIDs
#=============================================================
function Get-AvailableSSIDs {
    $AvailableSSIDs = @()
    try {
        netsh wlan show networks mode=bssid | Out-Null
        Start-Sleep -Seconds 3
        $ScanResults = netsh wlan show networks mode=bssid 2>$null
        foreach ($line in $ScanResults) {
            if ($line -match "^\s*SSID\s*\d*\s*:\s*(.+)$") {
                $ssid = $Matches[1].Trim()
                if ($ssid -and $AvailableSSIDs -notcontains $ssid) { $AvailableSSIDs += $ssid }
            }
        }
    } catch {
        Write-Log "Error running netsh scan: $($_.Exception.Message)"
    }
    return $AvailableSSIDs
}

#=============================================================
# Main Script
#=============================================================
Write-Log "===== Script execution started ====="

$SkipWiFi = $false

#-------------------------------------------------------------
# Skip Wi-Fi if LAN is active
#-------------------------------------------------------------
$LanAdapter = Is-LANActive
if ($LanAdapter) {

    Write-Log "Detected active LAN with connectivity on '$($LanAdapter.Name)'."
    Write-Log "Since LAN is active, skipping Wi-Fi connection steps — but verifying Wi-Fi adapter availability and status."

    # Collect ALL Wi-Fi adapters (including disabled/missing)
    $AllWiFiAdapters = Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { $_.PhysicalMediaType -eq 'Native 802.11' }

    if (-not $AllWiFiAdapters) {
        Write-Log "Wi-Fi adapter not present. Attempting to enable any hidden / offline Wi-Fi interfaces..."

        try {
            Enable-NetAdapter -Name "*Wi-Fi*" -Confirm:$false -ErrorAction SilentlyContinue
            Enable-NetAdapter -InterfaceDescription "*Wireless*" -Confirm:$false -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 5
            Write-Log "Enable command issued for hidden Wi-Fi interfaces."
        }
        catch {
            Write-Log "Failed attempting to enable hidden Wi-Fi adapters: $($_.Exception.Message)"
        }
    }
    else {

        foreach ($adapter in $AllWiFiAdapters) {

            Write-Log "Wi-Fi adapter found: '$($adapter.Name)' - Status: $($adapter.Status)"

            switch ($adapter.Status) {

                "Disabled" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' is DISABLED. Attempting to enable..."

                    try {
                        Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction Stop
                        Start-Sleep -Seconds 5
                        Write-Log "Adapter '$($adapter.Name)' successfully enabled."
                    }
                    catch {
                        Write-Log "Enable FAILED for '$($adapter.Name)': $($_.Exception.Message)"
                    }
                }

                "Not Present" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' is NOT PRESENT. Attempting to enable..."
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep 5
                }

                "Absent" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' is ABSENT. Attempting to enable..."
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep 5
                }

                "Unknown" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' status UNKNOWN. Attempting to enable..."
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep 5
                }

                "Down" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' is DOWN. Attempting to enable..."
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep 5
                }

                "Up" {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' is active and operational."
                }

                default {
                    Write-Log "Wi-Fi adapter '$($adapter.Name)' unknown state '$($adapter.Status)'. Attempting enable..."
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep 5
                }
            }
        }
    }

    # Finished adapter validation → now skip Wi-Fi workflow
    $SkipWiFi = $true
}

#-------------------------------------------------------------
# Detect current Wi-Fi
#-------------------------------------------------------------
$CurrentInfo = Get-CurrentWiFi
$CurrentSSID = $CurrentInfo.SSID
$CurrentAdapter = $CurrentInfo.Adapter

if ($CurrentSSID) {
    Write-Log "Currently connected to Wi-Fi: $CurrentSSID (Adapter: $CurrentAdapter)"
} else {
    Write-Log "Not currently connected to any Wi-Fi network."
}

#-------------------------------------------------------------
# Identify Wi-Fi adapter
#-------------------------------------------------------------
$WiFiAdapter = Get-NetAdapter |
    Where-Object { $_.Status -ne 'Disabled' -and $_.PhysicalMediaType -eq 'Native 802.11' } |
    Select-Object -First 1

if (-not $WiFiAdapter) {
    Write-Log "No Wi-Fi adapter found. Skipping Wi-Fi operations."
    $SkipWiFi = $true
}

#-------------------------------------------------------------
# Perform Wi-Fi operations only if not skipped
#-------------------------------------------------------------
if (-not $SkipWiFi) {
    Write-Log "Detected Wi-Fi adapter: $($WiFiAdapter.Name)"
    
    # Reset Wi-Fi adapter
    Write-Log "Resetting Wi-Fi adapter '$($WiFiAdapter.Name)'..."
    Disable-NetAdapter -Name $WiFiAdapter.Name -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
    Start-Sleep -Seconds 5
    Enable-NetAdapter -Name $WiFiAdapter.Name -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
    if (-not (Wait-ForAdapterUp -adapterName $WiFiAdapter.Name -timeoutSeconds 40)) {
        Write-Log "Wi-Fi adapter failed to recover. Skipping Wi-Fi operations."
        $SkipWiFi = $true
    }
    Start-Sleep -Seconds 5

    if (-not $SkipWiFi) {
        # First scan
        $AvailableSSIDs = Get-AvailableSSIDs
        if ($AvailableSSIDs -contains $TargetSSID) {
            Write-Log "SSID '$TargetSSID' detected on first scan."
        } else {
            Write-Log "SSID '$TargetSSID' not detected on first scan. Waiting 5 seconds before second attempt..."
            Start-Sleep -Seconds 5
            $AvailableSSIDs = Get-AvailableSSIDs
            if ($AvailableSSIDs -contains $TargetSSID) {
                Write-Log "SSID '$TargetSSID' detected on second scan."
            } else {
                Write-Log "SSID '$TargetSSID' not detected after second scan. Skipping connection."
                $SkipWiFi = $true
            }
        }
    }

    #-------------------------------------------------------------
    # Disconnect current Wi-Fi if needed
    #-------------------------------------------------------------
    if (-not $SkipWiFi -and $CurrentSSID) {
        Write-Log "Disconnecting from current network '$CurrentSSID'..."
        netsh wlan disconnect | Out-Null

        Write-Log "Forgetting network '$CurrentSSID'..."
        netsh wlan delete profile name="$CurrentSSID" | Out-Null
    }

    #-------------------------------------------------------------
    # Connect to target SSID
    #-------------------------------------------------------------
    if (-not $SkipWiFi) {
        Write-Log "Attempting connection to '$TargetSSID'..."
        netsh wlan connect name="$TargetSSID" | Out-Null

        # Verify connection
        $timeout = 40
        $connected = $false
        for ($i = 0; $i -lt $timeout; $i++) {
            Start-Sleep -Seconds 1
            $Check = Get-CurrentWiFi
            if ($Check.SSID -eq $TargetSSID) {
                $connected = $true
                $ConnectedAdapter = $Check.Adapter
                break
            }
        }

        if ($connected) {
            Write-Log "Successfully connected to '$TargetSSID' (Adapter: $ConnectedAdapter)."
            Start-Sleep -Seconds 30
        } else {
            Write-Log "Failed to verify connection to '$TargetSSID' within $timeout seconds."
        }
    }
}

Set-Regkey

Write-Log "===== Script execution completed ====="
