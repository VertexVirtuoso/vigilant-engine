#Requires -Version 5.1

<#
.SYNOPSIS
    Windows System Information Collection Script - Comprehensive system diagnostic tool

.DESCRIPTION
    Collects detailed system information from Windows machines for debugging and troubleshooting purposes.
    Similar to Linux's dmesg and other diagnostic tools, this script provides comprehensive hardware,
    system configuration, driver, and event log information.

.PARAMETER OutputPath
    Directory path where output files will be saved. Defaults to current directory.

.PARAMETER OutputFormat
    Output format(s) to generate. Valid values: Console, JSON, HTML, CSV, Text, All
    Defaults to Console output only.

.PARAMETER LogLevel
    Logging level for the script execution. Valid values: Silent, Error, Warning, Info, Verbose
    Defaults to Info.

.PARAMETER IncludeSensitive
    Include potentially sensitive information in the output (serial numbers, network details)
    Defaults to False for security.

.PARAMETER TimeoutSeconds
    Timeout in seconds for WMI queries. Defaults to 30 seconds.

.PARAMETER RemoteComputer
    Target remote computer name for system information collection.
    Requires appropriate permissions on the target system.

.EXAMPLE
    .\Get-SystemInfo.ps1
    Runs the script with default settings (console output only)

.EXAMPLE
    .\Get-SystemInfo.ps1 -OutputFormat All -OutputPath "C:\Reports"
    Generates all output formats and saves them to C:\Reports

.EXAMPLE
    .\Get-SystemInfo.ps1 -OutputFormat JSON -IncludeSensitive:$false -LogLevel Verbose
    Generates JSON output without sensitive info and verbose logging

.NOTES
    Author: System Information Collection Project
    Requires: PowerShell 5.1 or higher, Local Administrator privileges (for full information)
    
.LINK
    https://github.com/your-repo/pc-information
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidateScript({Test-Path $_ -PathType Container})]
    [string]$OutputPath = (Get-Location).Path,
    
    [Parameter()]
    [ValidateSet('Console', 'JSON', 'HTML', 'CSV', 'Text', 'All')]
    [string[]]$OutputFormat = @('Console'),
    
    [Parameter()]
    [ValidateSet('Silent', 'Error', 'Warning', 'Info', 'Verbose')]
    [string]$LogLevel = 'Info',
    
    [Parameter()]
    [switch]$IncludeSensitive = $false,
    
    [Parameter()]
    [ValidateRange(10, 300)]
    [int]$TimeoutSeconds = 30,
    
    [Parameter()]
    [string]$RemoteComputer = $null
)

# Determine project root and setup directories
$script:ProjectRoot = if (Test-Path (Join-Path $PSScriptRoot "..\.gitignore")) { 
    Split-Path $PSScriptRoot -Parent 
} else { 
    $OutputPath 
}

$script:LogsDir = Join-Path $script:ProjectRoot "logs"
$script:OutputDir = Join-Path $script:ProjectRoot "output"
$script:JsonOutputDir = Join-Path $script:OutputDir "json"
$script:HtmlOutputDir = Join-Path $script:OutputDir "html"
$script:CsvOutputDir = Join-Path $script:OutputDir "csv"

# Ensure directories exist
@($script:LogsDir, $script:OutputDir, $script:JsonOutputDir, $script:HtmlOutputDir, $script:CsvOutputDir) | ForEach-Object {
    if (-not (Test-Path $_)) { New-Item -Path $_ -ItemType Directory -Force | Out-Null }
}

# Global variables
$script:LogLevel = $LogLevel
$script:StartTime = Get-Date
$script:LogFile = Join-Path $script:LogsDir "SystemInfo-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
$script:SystemInfo = @{}
$script:Errors = @()
$script:Progress = 0
$script:TotalSteps = 10

# Logging functions
function Write-Log {
    param(
        [Parameter(Mandatory)]
        [string]$Message,
        
        [Parameter()]
        [ValidateSet('Silent', 'Error', 'Warning', 'Info', 'Verbose')]
        [string]$Level = 'Info',
        
        [Parameter()]
        [switch]$NoConsole
    )
    
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $logEntry = "[$timestamp] [$Level] $Message"
    
    # Determine if we should output based on current log level
    $levelPriority = @{
        'Silent' = 0
        'Error' = 1 
        'Warning' = 2
        'Info' = 3
        'Verbose' = 4
    }
    
    if ($levelPriority[$Level] -le $levelPriority[$script:LogLevel]) {
        if (-not $NoConsole) {
            switch ($Level) {
                'Error' { Write-Host $logEntry -ForegroundColor Red }
                'Warning' { Write-Host $logEntry -ForegroundColor Yellow }
                'Info' { Write-Host $logEntry -ForegroundColor White }
                'Verbose' { Write-Host $logEntry -ForegroundColor Gray }
                default { Write-Host $logEntry }
            }
        }
    }
    
    # Always log to file if path is available
    if ($script:LogFile) {
        Add-Content -Path $script:LogFile -Value $logEntry -ErrorAction SilentlyContinue
    }
}

function Write-Progress-Custom {
    param(
        [Parameter(Mandatory)]
        [string]$Activity,
        
        [Parameter()]
        [string]$Status = '',
        
        [Parameter()]
        [int]$PercentComplete = 0
    )
    
    $script:Progress = $PercentComplete
    Write-Progress -Activity $Activity -Status $Status -PercentComplete $PercentComplete
    Write-Log "Progress: $Activity - $Status ($PercentComplete%)" -Level 'Verbose'
}

# Error handling functions
function Add-SystemError {
    param(
        [Parameter(Mandatory)]
        [string]$Category,
        
        [Parameter(Mandatory)]
        [string]$Message,
        
        [Parameter()]
        [System.Management.Automation.ErrorRecord]$ErrorRecord = $null
    )
    
    $errorInfo = @{
        Timestamp = Get-Date
        Category = $Category
        Message = $Message
        ErrorRecord = $ErrorRecord
    }
    
    $script:Errors += $errorInfo
    Write-Log "ERROR in $Category : $Message" -Level 'Error'
    
    if ($ErrorRecord) {
        Write-Log "Exception: $($ErrorRecord.Exception.Message)" -Level 'Error'
    }
}

# WMI query with timeout protection
function Invoke-WMIQuerySafe {
    param(
        [Parameter(Mandatory)]
        [string]$Query,
        
        [Parameter()]
        [string]$Namespace = 'root\cimv2',
        
        [Parameter()]
        [string]$ComputerName = $env:COMPUTERNAME,
        
        [Parameter()]
        [int]$TimeoutSeconds = $script:TimeoutSeconds
    )
    
    try {
        Write-Log "Executing WMI Query: $Query" -Level 'Verbose'
        
        $job = Start-Job -ScriptBlock {
            param($Query, $Namespace, $ComputerName)
            Get-WmiObject -Query $Query -Namespace $Namespace -ComputerName $ComputerName -ErrorAction Stop
        } -ArgumentList $Query, $Namespace, $ComputerName
        
        $result = Wait-Job -Job $job -Timeout $TimeoutSeconds
        
        if ($result) {
            $data = Receive-Job -Job $job
            Remove-Job -Job $job -Force
            return $data
        }
        else {
            Remove-Job -Job $job -Force
            throw "WMI query timed out after $TimeoutSeconds seconds"
        }
    }
    catch {
        Add-SystemError -Category 'WMI Query' -Message "Failed to execute query: $Query" -ErrorRecord $_
        return $null
    }
}

# Simplified data query function
function Invoke-SystemQuery {
    param(
        [Parameter(Mandatory)]
        [string]$ClassName,
        
        [Parameter()]
        [string]$ComputerName = $env:COMPUTERNAME
    )
    
    try {
        Write-Log "Querying $ClassName" -Level 'Verbose'
        
        # Try WMI first (more reliable in many environments)
        try {
            $result = Get-WmiObject -Class $ClassName -ComputerName $ComputerName -ErrorAction Stop
            if ($result) {
                Write-Log "Successfully retrieved $ClassName data via WMI" -Level 'Verbose'
                return $result
            }
        }
        catch {
            # Fallback to CIM
            try {
                $result = Get-CimInstance -ClassName $ClassName -ComputerName $ComputerName -ErrorAction Stop
                if ($result) {
                    Write-Log "Successfully retrieved $ClassName data via CIM" -Level 'Verbose'
                    return $result
                }
            }
            catch {
                throw "Both WMI and CIM failed for $ClassName"
            }
        }
        
        return $null
    }
    catch {
        Add-SystemError -Category 'Data Query' -Message "Failed to query $ClassName" -ErrorRecord $_
        return $null
    }
}

# Initialize script execution
function Initialize-SystemInfoCollection {
    Write-Log "Starting Windows System Information Collection" -Level 'Info'
    Write-Log "PowerShell Version: $($PSVersionTable.PSVersion)" -Level 'Info'
    Write-Log "Execution Policy: $(Get-ExecutionPolicy)" -Level 'Info'
    Write-Log "Running as Administrator: $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))" -Level 'Info'
    
    if ($RemoteComputer) {
        Write-Log "Target Computer: $RemoteComputer" -Level 'Info'
        # Test connectivity
        try {
            Test-Connection -ComputerName $RemoteComputer -Count 1 -Quiet -ErrorAction Stop
            Write-Log "Successfully connected to remote computer: $RemoteComputer" -Level 'Info'
        }
        catch {
            Add-SystemError -Category 'Remote Connection' -Message "Failed to connect to remote computer: $RemoteComputer" -ErrorRecord $_
            throw "Cannot connect to remote computer"
        }
    }
    
    Write-Log "Output Path: $OutputPath" -Level 'Info'
    Write-Log "Output Formats: $($OutputFormat -join ', ')" -Level 'Info'
    Write-Log "Include Sensitive Information: $IncludeSensitive" -Level 'Info'
    Write-Log "WMI Timeout: $TimeoutSeconds seconds" -Level 'Info'
}

# Main execution function
function Start-SystemInfoCollection {
    try {
        Initialize-SystemInfoCollection
        
        Write-Progress-Custom -Activity "System Information Collection" -Status "Initializing..." -PercentComplete 0
        
        # Phase 1: Hardware Information Collection
        Write-Progress-Custom -Activity "System Information Collection" -Status "Collecting hardware information..." -PercentComplete 10
        Collect-HardwareInformation
        
        # Phase 2: System Configuration
        Write-Progress-Custom -Activity "System Information Collection" -Status "Collecting system configuration..." -PercentComplete 30
        Collect-SystemConfiguration
        
        # Phase 3: Driver and Device Information
        Write-Progress-Custom -Activity "System Information Collection" -Status "Collecting driver and device information..." -PercentComplete 50
        Collect-DriverDeviceInformation
        
        # Phase 4: System Logs and Events
        Write-Progress-Custom -Activity "System Information Collection" -Status "Collecting system logs and events..." -PercentComplete 70
        Collect-SystemLogsEvents
        
        # Phase 5: Generate Output
        Write-Progress-Custom -Activity "System Information Collection" -Status "Generating output..." -PercentComplete 90
        Generate-Output
        
        Write-Progress-Custom -Activity "System Information Collection" -Status "Completed" -PercentComplete 100
        
        $endTime = Get-Date
        $duration = $endTime - $script:StartTime
        Write-Log "System information collection completed in $($duration.TotalSeconds) seconds" -Level 'Info'
        
        if ($script:Errors.Count -gt 0) {
            Write-Log "Collection completed with $($script:Errors.Count) errors" -Level 'Warning'
        }
    }
    catch {
        Add-SystemError -Category 'Main Execution' -Message "Critical error during system information collection" -ErrorRecord $_
        throw
    }
    finally {
        Write-Progress -Activity "System Information Collection" -Completed
    }
}

# Hardware Information Collection Functions
function Collect-HardwareInformation {
    Write-Log "Starting hardware information collection" -Level 'Info'
    
    $script:SystemInfo.Hardware = @{}
    
    # Collect motherboard information
    Collect-MotherboardInfo
    
    # Collect CPU information  
    Collect-CPUInfo
    
    # Collect memory information
    Collect-MemoryInfo
    
    # Collect storage information
    Collect-StorageInfo
    
    Write-Log "Hardware information collection completed" -Level 'Info'
}

function Collect-MotherboardInfo {
    Write-Log "Collecting motherboard information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.Hardware.Motherboard = @{}
        
        # Get motherboard details
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        $baseBoard = Invoke-SystemQuery -ClassName 'Win32_BaseBoard' -ComputerName $computerName
        if ($baseBoard) {
            $script:SystemInfo.Hardware.Motherboard.Manufacturer = $baseBoard.Manufacturer
            $script:SystemInfo.Hardware.Motherboard.Product = $baseBoard.Product
            $script:SystemInfo.Hardware.Motherboard.Version = $baseBoard.Version
            $script:SystemInfo.Hardware.Motherboard.SerialNumber = if ($IncludeSensitive) { $baseBoard.SerialNumber } else { "[REDACTED]" }
        }
        
        # Get BIOS information
        $bios = Invoke-SystemQuery -ClassName 'Win32_BIOS' -ComputerName $computerName
        if ($bios) {
            $script:SystemInfo.Hardware.Motherboard.BIOS = @{
                Manufacturer = $bios.Manufacturer
                Version = $bios.SMBIOSBIOSVersion
                ReleaseDate = $bios.ReleaseDate
                SerialNumber = if ($IncludeSensitive) { $bios.SerialNumber } else { "[REDACTED]" }
            }
        }
        
        # Get computer system info for additional motherboard details
        $computerSystem = Invoke-SystemQuery -ClassName 'Win32_ComputerSystem' -ComputerName $computerName
        if ($computerSystem) {
            $script:SystemInfo.Hardware.Motherboard.SystemManufacturer = $computerSystem.Manufacturer
            $script:SystemInfo.Hardware.Motherboard.SystemModel = $computerSystem.Model
        }
        
        Write-Log "Motherboard information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'Hardware' -Message 'Failed to collect motherboard information' -ErrorRecord $_
    }
}

function Collect-CPUInfo {
    Write-Log "Collecting CPU information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.Hardware.CPU = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get processor information
        $processors = Invoke-SystemQuery -ClassName 'Win32_Processor' -ComputerName $computerName
        if ($processors) {
            $cpuInfo = @()
            
            foreach ($cpu in $processors) {
                $cpuData = @{
                    Name = $cpu.Name
                    Manufacturer = $cpu.Manufacturer
                    Architecture = switch ($cpu.Architecture) {
                        0 { "x86" }
                        1 { "MIPS" }
                        2 { "Alpha" }
                        3 { "PowerPC" }
                        6 { "Intel Itanium" }
                        9 { "x64" }
                        default { "Unknown ($($cpu.Architecture))" }
                    }
                    Family = $cpu.Family
                    Model = $cpu.Model
                    Stepping = $cpu.Stepping
                    NumberOfCores = $cpu.NumberOfCores
                    NumberOfLogicalProcessors = $cpu.NumberOfLogicalProcessors
                    ThreadCount = $cpu.ThreadCount
                    MaxClockSpeed = "$($cpu.MaxClockSpeed) MHz"
                    CurrentClockSpeed = "$($cpu.CurrentClockSpeed) MHz"
                    L2CacheSize = "$($cpu.L2CacheSize) KB"
                    L3CacheSize = "$($cpu.L3CacheSize) KB"
                    ProcessorId = if ($IncludeSensitive) { $cpu.ProcessorId } else { "[REDACTED]" }
                    SocketDesignation = $cpu.SocketDesignation
                }
                
                # Get additional CPU features if available
                try {
                    $cpuFeatures = @()
                    if ($cpu.VMMonitorModeExtensions) { $cpuFeatures += "VMX" }
                    if ($cpu.SecondLevelAddressTranslationExtensions) { $cpuFeatures += "SLAT" }
                    if ($cpu.VirtualizationFirmwareEnabled) { $cpuFeatures += "VT-Enabled" }
                    $cpuData.Features = $cpuFeatures -join ", "
                }
                catch {
                    $cpuData.Features = "Unable to determine"
                }
                
                $cpuInfo += $cpuData
            }
            
            $script:SystemInfo.Hardware.CPU.Processors = $cpuInfo
            $script:SystemInfo.Hardware.CPU.Count = $processors.Count
        }
        
        Write-Log "CPU information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'Hardware' -Message 'Failed to collect CPU information' -ErrorRecord $_
    }
}

function Collect-MemoryInfo {
    Write-Log "Collecting memory information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.Hardware.Memory = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get total physical memory from computer system
        $computerSystem = Invoke-SystemQuery -ClassName 'Win32_ComputerSystem' -ComputerName $computerName
        if ($computerSystem) {
            $script:SystemInfo.Hardware.Memory.TotalPhysicalMemory = [math]::Round($computerSystem.TotalPhysicalMemory / 1GB, 2)
            $script:SystemInfo.Hardware.Memory.TotalPhysicalMemoryBytes = $computerSystem.TotalPhysicalMemory
        }
        
        # Get available memory
        $availableMemory = Invoke-SystemQuery -ClassName 'Win32_PerfRawData_PerfOS_Memory' -ComputerName $computerName
        if ($availableMemory) {
            $script:SystemInfo.Hardware.Memory.AvailableMemoryBytes = $availableMemory.AvailableBytes
            $script:SystemInfo.Hardware.Memory.AvailableMemoryGB = [math]::Round($availableMemory.AvailableBytes / 1GB, 2)
        }
        
        # Get physical memory modules
        $memoryModules = Invoke-SystemQuery -ClassName 'Win32_PhysicalMemory' -ComputerName $computerName
        if ($memoryModules) {
            $moduleInfo = @()
            
            foreach ($module in $memoryModules) {
                $moduleData = @{
                    BankLabel = $module.BankLabel
                    Capacity = [math]::Round($module.Capacity / 1GB, 2)
                    CapacityBytes = $module.Capacity
                    Speed = "$($module.Speed) MHz"
                    Manufacturer = $module.Manufacturer
                    PartNumber = $module.PartNumber
                    SerialNumber = if ($IncludeSensitive) { $module.SerialNumber } else { "[REDACTED]" }
                    MemoryType = switch ($module.MemoryType) {
                        0 { "Unknown" }
                        1 { "Other" }
                        2 { "DRAM" }
                        3 { "Synchronous DRAM" }
                        4 { "Cache DRAM" }
                        5 { "EDO" }
                        6 { "EDRAM" }
                        7 { "VRAM" }
                        8 { "SRAM" }
                        9 { "RAM" }
                        10 { "ROM" }
                        11 { "Flash" }
                        12 { "EEPROM" }
                        13 { "FEPROM" }
                        14 { "EPROM" }
                        15 { "CDRAM" }
                        16 { "3DRAM" }
                        17 { "SDRAM" }
                        18 { "SGRAM" }
                        19 { "RDRAM" }
                        20 { "DDR" }
                        21 { "DDR2" }
                        22 { "DDR2 FB-DIMM" }
                        24 { "DDR3" }
                        25 { "FBD2" }
                        26 { "DDR4" }
                        27 { "LPDDR" }
                        28 { "LPDDR2" }
                        29 { "LPDDR3" }
                        30 { "LPDDR4" }
                        default { "Unknown ($($module.MemoryType))" }
                    }
                    FormFactor = switch ($module.FormFactor) {
                        8 { "DIMM" }
                        12 { "SO-DIMM" }
                        13 { "Micro-DIMM" }
                        default { "Unknown ($($module.FormFactor))" }
                    }
                }
                
                $moduleInfo += $moduleData
            }
            
            $script:SystemInfo.Hardware.Memory.Modules = $moduleInfo
            $script:SystemInfo.Hardware.Memory.ModuleCount = $memoryModules.Count
        }
        
        Write-Log "Memory information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'Hardware' -Message 'Failed to collect memory information' -ErrorRecord $_
    }
}

function Collect-StorageInfo {
    Write-Log "Collecting storage information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.Hardware.Storage = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get physical disk drives
        $diskDrives = Invoke-SystemQuery -ClassName 'Win32_DiskDrive' -ComputerName $computerName
        if ($diskDrives) {
            $driveInfo = @()
            
            foreach ($drive in $diskDrives) {
                $driveData = @{
                    Model = $drive.Model
                    Manufacturer = $drive.Manufacturer
                    SerialNumber = if ($IncludeSensitive) { $drive.SerialNumber } else { "[REDACTED]" }
                    Size = [math]::Round($drive.Size / 1GB, 2)
                    SizeBytes = $drive.Size
                    InterfaceType = $drive.InterfaceType
                    MediaType = $drive.MediaType
                    Partitions = $drive.Partitions
                    Status = $drive.Status
                }
                
                # Try to get additional disk information
                try {
                    $diskPartition = Invoke-SystemQuery -ClassName "Win32_DiskPartition" -ComputerName $computerName | 
                                   Where-Object { $_.DiskIndex -eq $drive.Index }
                    if ($diskPartition) {
                        $driveData.PartitionInfo = @()
                        foreach ($partition in $diskPartition) {
                            $driveData.PartitionInfo += @{
                                Size = [math]::Round($partition.Size / 1GB, 2)
                                StartingOffset = $partition.StartingOffset
                                Type = $partition.Type
                                Bootable = $partition.Bootable
                                Primary = $partition.PrimaryPartition
                            }
                        }
                    }
                }
                catch {
                    Write-Log "Could not get partition info for drive: $($drive.Model)" -Level 'Verbose'
                }
                
                $driveInfo += $driveData
            }
            
            $script:SystemInfo.Hardware.Storage.PhysicalDrives = $driveInfo
            $script:SystemInfo.Hardware.Storage.PhysicalDriveCount = $diskDrives.Count
        }
        
        # Get logical disk information
        $logicalDisks = Invoke-SystemQuery -ClassName 'Win32_LogicalDisk' -ComputerName $computerName
        if ($logicalDisks) {
            $logicalDriveInfo = @()
            
            foreach ($disk in $logicalDisks) {
                $diskData = @{
                    DeviceID = $disk.DeviceID
                    DriveType = switch ($disk.DriveType) {
                        1 { "No Root Directory" }
                        2 { "Removable Disk" }
                        3 { "Local Disk" }
                        4 { "Network Drive" }
                        5 { "Compact Disc" }
                        6 { "RAM Disk" }
                        default { "Unknown ($($disk.DriveType))" }
                    }
                    FileSystem = $disk.FileSystem
                    Size = if ($disk.Size) { [math]::Round($disk.Size / 1GB, 2) } else { 0 }
                    FreeSpace = if ($disk.FreeSpace) { [math]::Round($disk.FreeSpace / 1GB, 2) } else { 0 }
                    UsedSpace = if ($disk.Size -and $disk.FreeSpace) { [math]::Round(($disk.Size - $disk.FreeSpace) / 1GB, 2) } else { 0 }
                    PercentFree = if ($disk.Size -gt 0) { [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1) } else { 0 }
                    VolumeName = $disk.VolumeName
                    VolumeSerialNumber = if ($IncludeSensitive) { $disk.VolumeSerialNumber } else { "[REDACTED]" }
                }
                
                $logicalDriveInfo += $diskData
            }
            
            $script:SystemInfo.Hardware.Storage.LogicalDisks = $logicalDriveInfo
        }
        
        Write-Log "Storage information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'Hardware' -Message 'Failed to collect storage information' -ErrorRecord $_
    }
}

function Collect-SystemConfiguration {
    Write-Log "Starting system configuration collection" -Level 'Info'
    
    $script:SystemInfo.SystemConfiguration = @{}
    
    # Collect operating system information
    Collect-OSInfo
    
    # Collect network configuration
    Collect-NetworkInfo
    
    # Collect security information
    Collect-SecurityInfo
    
    Write-Log "System configuration collection completed" -Level 'Info'
}

function Collect-OSInfo {
    Write-Log "Collecting operating system information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.SystemConfiguration.OperatingSystem = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get OS information from Win32_OperatingSystem
        $os = Invoke-SystemQuery -ClassName 'Win32_OperatingSystem' -ComputerName $computerName
        if ($os) {
            $installDate = [DateTime]::ParseExact($os.InstallDate.Split('.')[0], 'yyyyMMddHHmmss', $null)
            $lastBootTime = [DateTime]::ParseExact($os.LastBootUpTime.Split('.')[0], 'yyyyMMddHHmmss', $null)
            $uptime = (Get-Date) - $lastBootTime
            
            $script:SystemInfo.SystemConfiguration.OperatingSystem = @{
                Caption = $os.Caption
                Version = $os.Version
                BuildNumber = $os.BuildNumber
                OSArchitecture = $os.OSArchitecture
                ServicePackMajorVersion = $os.ServicePackMajorVersion
                ServicePackMinorVersion = $os.ServicePackMinorVersion
                InstallDate = $installDate.ToString('yyyy-MM-dd HH:mm:ss')
                LastBootUpTime = $lastBootTime.ToString('yyyy-MM-dd HH:mm:ss')
                UptimeDays = [math]::Round($uptime.TotalDays, 1)
                UptimeHours = [math]::Round($uptime.TotalHours, 1)
                SystemDirectory = $os.SystemDirectory
                WindowsDirectory = $os.WindowsDirectory
                CountryCode = $os.CountryCode
                Locale = $os.Locale
                TimeZone = $os.CurrentTimeZone
                TotalVisibleMemorySize = "$([math]::Round($os.TotalVisibleMemorySize / 1MB, 2)) GB"
                FreePhysicalMemory = "$([math]::Round($os.FreePhysicalMemory / 1MB, 2)) GB"
            }
        }
        
        # Get additional system information
        $computerSystem = Invoke-SystemQuery -ClassName 'Win32_ComputerSystem' -ComputerName $computerName
        if ($computerSystem) {
            $script:SystemInfo.SystemConfiguration.OperatingSystem.Domain = $computerSystem.Domain
            $script:SystemInfo.SystemConfiguration.OperatingSystem.Workgroup = $computerSystem.Workgroup
            $script:SystemInfo.SystemConfiguration.OperatingSystem.PartOfDomain = $computerSystem.PartOfDomain
            $script:SystemInfo.SystemConfiguration.OperatingSystem.SystemType = $computerSystem.SystemType
        }
        
        # Get Windows features information
        try {
            $features = Get-WindowsOptionalFeature -Online -ErrorAction SilentlyContinue | Where-Object { $_.State -eq 'Enabled' }
            if ($features) {
                $script:SystemInfo.SystemConfiguration.OperatingSystem.EnabledFeatures = $features.FeatureName
            }
        }
        catch {
            Write-Log "Could not retrieve Windows features information" -Level 'Verbose'
        }
        
        Write-Log "Operating system information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'System Configuration' -Message 'Failed to collect operating system information' -ErrorRecord $_
    }
}

function Collect-NetworkInfo {
    Write-Log "Collecting network configuration" -Level 'Verbose'
    
    try {
        $script:SystemInfo.SystemConfiguration.Network = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get network adapters
        $adapters = Invoke-SystemQuery -ClassName 'Win32_NetworkAdapter' -ComputerName $computerName
        if ($adapters) {
            $adapterInfo = @()
            foreach ($adapter in ($adapters | Where-Object { $_.NetConnectionStatus -eq 2 -or $_.NetConnectionStatus -eq 7 })) {
                $adapterData = @{
                    Name = $adapter.Name
                    Description = $adapter.Description
                    MACAddress = if ($IncludeSensitive) { $adapter.MACAddress } else { "[REDACTED]" }
                    AdapterType = $adapter.AdapterType
                    Speed = if ($adapter.Speed) { "$([math]::Round($adapter.Speed / 1MB, 0)) Mbps" } else { "Unknown" }
                    ConnectionStatus = switch ($adapter.NetConnectionStatus) {
                        2 { "Connected" }
                        7 { "Media Disconnected" }
                        default { "Unknown ($($adapter.NetConnectionStatus))" }
                    }
                }
                $adapterInfo += $adapterData
            }
            $script:SystemInfo.SystemConfiguration.Network.Adapters = $adapterInfo
        }
        
        # Get IP configuration
        $ipConfigs = Invoke-SystemQuery -ClassName 'Win32_NetworkAdapterConfiguration' -ComputerName $computerName
        if ($ipConfigs) {
            $configInfo = @()
            foreach ($config in ($ipConfigs | Where-Object { $_.IPEnabled -eq $true })) {
                $configData = @{
                    Description = $config.Description
                    IPAddress = if ($IncludeSensitive) { $config.IPAddress } else { @("[REDACTED]") }
                    SubnetMask = if ($IncludeSensitive) { $config.IPSubnet } else { @("[REDACTED]") }
                    DefaultGateway = if ($IncludeSensitive) { $config.DefaultIPGateway } else { @("[REDACTED]") }
                    DNSServers = if ($IncludeSensitive) { $config.DNSServerSearchOrder } else { @("[REDACTED]") }
                    DHCPEnabled = $config.DHCPEnabled
                    DHCPServer = if ($IncludeSensitive) { $config.DHCPServer } else { "[REDACTED]" }
                    WINSPrimaryServer = if ($IncludeSensitive) { $config.WINSPrimaryServer } else { "[REDACTED]" }
                }
                $configInfo += $configData
            }
            $script:SystemInfo.SystemConfiguration.Network.IPConfiguration = $configInfo
        }
        
        # Get network shares
        $shares = Invoke-SystemQuery -ClassName 'Win32_Share' -ComputerName $computerName
        if ($shares) {
            $shareInfo = @()
            foreach ($share in $shares) {
                $shareData = @{
                    Name = $share.Name
                    Path = if ($IncludeSensitive) { $share.Path } else { "[REDACTED]" }
                    Description = $share.Description
                    Type = switch ($share.Type) {
                        0 { "Disk Drive" }
                        1 { "Print Queue" }
                        2 { "Device" }
                        3 { "IPC" }
                        default { "Unknown ($($share.Type))" }
                    }
                }
                $shareInfo += $shareData
            }
            $script:SystemInfo.SystemConfiguration.Network.Shares = $shareInfo
        }
        
        Write-Log "Network configuration collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'System Configuration' -Message 'Failed to collect network configuration' -ErrorRecord $_
    }
}

function Collect-SecurityInfo {
    Write-Log "Collecting security information" -Level 'Verbose'
    
    try {
        $script:SystemInfo.SystemConfiguration.Security = @{}
        $computerName = if ($RemoteComputer) { $RemoteComputer } else { $env:COMPUTERNAME }
        
        # Get Windows Defender status
        try {
            $defenderStatus = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($defenderStatus) {
                $script:SystemInfo.SystemConfiguration.Security.WindowsDefender = @{
                    AntivirusEnabled = $defenderStatus.AntivirusEnabled
                    AntivirusSignatureLastUpdated = $defenderStatus.AntivirusSignatureLastUpdated
                    QuickScanStartTime = $defenderStatus.QuickScanStartTime
                    QuickScanEndTime = $defenderStatus.QuickScanEndTime
                    RealTimeProtectionEnabled = $defenderStatus.RealTimeProtectionEnabled
                    BehaviorMonitorEnabled = $defenderStatus.BehaviorMonitorEnabled
                    IoavProtectionEnabled = $defenderStatus.IoavProtectionEnabled
                    NISEnabled = $defenderStatus.NISEnabled
                    OnAccessProtectionEnabled = $defenderStatus.OnAccessProtectionEnabled
                }
            }
        }
        catch {
            Write-Log "Could not retrieve Windows Defender status" -Level 'Verbose'
        }
        
        # Get Firewall status
        try {
            $firewallProfiles = @('Domain', 'Private', 'Public')
            $firewallInfo = @{}
            foreach ($profile in $firewallProfiles) {
                try {
                    $profileStatus = Get-NetFirewallProfile -Name $profile -ErrorAction SilentlyContinue
                    if ($profileStatus) {
                        $firewallInfo[$profile] = @{
                            Enabled = $profileStatus.Enabled
                            DefaultInboundAction = $profileStatus.DefaultInboundAction
                            DefaultOutboundAction = $profileStatus.DefaultOutboundAction
                        }
                    }
                }
                catch {
                    $firewallInfo[$profile] = @{ Status = "Unable to determine" }
                }
            }
            $script:SystemInfo.SystemConfiguration.Security.WindowsFirewall = $firewallInfo
        }
        catch {
            Write-Log "Could not retrieve Windows Firewall status" -Level 'Verbose'
        }
        
        # Get UAC status
        try {
            $uacKey = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -ErrorAction SilentlyContinue
            if ($uacKey) {
                $script:SystemInfo.SystemConfiguration.Security.UserAccountControl = @{
                    EnableLUA = $uacKey.EnableLUA -eq 1
                    ConsentPromptBehaviorAdmin = $uacKey.ConsentPromptBehaviorAdmin
                    ConsentPromptBehaviorUser = $uacKey.ConsentPromptBehaviorUser
                    PromptOnSecureDesktop = $uacKey.PromptOnSecureDesktop -eq 1
                }
            }
        }
        catch {
            Write-Log "Could not retrieve UAC status" -Level 'Verbose'
        }
        
        # Get BitLocker status
        try {
            $bitLockerVolumes = Get-BitLockerVolume -ErrorAction SilentlyContinue
            if ($bitLockerVolumes) {
                $bitLockerInfo = @()
                foreach ($volume in $bitLockerVolumes) {
                    $volumeData = @{
                        MountPoint = $volume.MountPoint
                        VolumeType = $volume.VolumeType
                        ProtectionStatus = $volume.ProtectionStatus
                        LockStatus = $volume.LockStatus
                        EncryptionPercentage = $volume.EncryptionPercentage
                        VolumeStatus = $volume.VolumeStatus
                    }
                    $bitLockerInfo += $volumeData
                }
                $script:SystemInfo.SystemConfiguration.Security.BitLocker = $bitLockerInfo
            }
        }
        catch {
            Write-Log "Could not retrieve BitLocker status" -Level 'Verbose'
        }
        
        Write-Log "Security information collected successfully" -Level 'Verbose'
    }
    catch {
        Add-SystemError -Category 'System Configuration' -Message 'Failed to collect security information' -ErrorRecord $_
    }
}

function Collect-DriverDeviceInformation {
    Write-Log "Driver and device information collection - placeholder" -Level 'Info'
    # TODO: Implement driver and device collection functions
}

function Collect-SystemLogsEvents {
    Write-Log "System logs and events collection - placeholder" -Level 'Info'
    # TODO: Implement system logs and events collection functions
}

function Generate-Output {
    Write-Log "Generating output in requested formats" -Level 'Info'
    
    if ($OutputFormat -contains 'Console' -or $OutputFormat -contains 'All') {
        Show-ConsoleOutput
    }
    
    if ($OutputFormat -contains 'JSON' -or $OutputFormat -contains 'All') {
        Export-JSONOutput
    }
    
    if ($OutputFormat -contains 'HTML' -or $OutputFormat -contains 'All') {
        Export-HTMLOutput
    }
    
    if ($OutputFormat -contains 'CSV' -or $OutputFormat -contains 'All') {
        Export-CSVOutput
    }
}

function Show-ConsoleOutput {
    Write-Host "`n" -ForegroundColor White
    Write-Host "=" * 80 -ForegroundColor Cyan
    Write-Host "          WINDOWS SYSTEM INFORMATION REPORT" -ForegroundColor Cyan
    Write-Host "=" * 80 -ForegroundColor Cyan
    Write-Host "Generated: $(Get-Date)" -ForegroundColor Gray
    Write-Host ""
    
    # Hardware Information
    if ($script:SystemInfo.Hardware) {
        Write-Host "HARDWARE INFORMATION" -ForegroundColor Yellow
        Write-Host "-" * 40 -ForegroundColor Yellow
        
        # Motherboard
        if ($script:SystemInfo.Hardware.Motherboard) {
            Write-Host "`nMotherboard:" -ForegroundColor White
            $mb = $script:SystemInfo.Hardware.Motherboard
            if ($mb.SystemManufacturer) { Write-Host "  System: $($mb.SystemManufacturer) $($mb.SystemModel)" -ForegroundColor Gray }
            if ($mb.Manufacturer) { Write-Host "  Board: $($mb.Manufacturer) $($mb.Product) v$($mb.Version)" -ForegroundColor Gray }
            if ($mb.BIOS) { Write-Host "  BIOS: $($mb.BIOS.Manufacturer) $($mb.BIOS.Version) ($($mb.BIOS.ReleaseDate))" -ForegroundColor Gray }
        }
        
        # CPU
        if ($script:SystemInfo.Hardware.CPU -and $script:SystemInfo.Hardware.CPU.Processors) {
            Write-Host "`nProcessor(s):" -ForegroundColor White
            foreach ($cpu in $script:SystemInfo.Hardware.CPU.Processors) {
                Write-Host "  Name: $($cpu.Name)" -ForegroundColor Gray
                Write-Host "  Architecture: $($cpu.Architecture)" -ForegroundColor Gray
                Write-Host "  Cores/Threads: $($cpu.NumberOfCores)/$($cpu.NumberOfLogicalProcessors)" -ForegroundColor Gray
                Write-Host "  Max Speed: $($cpu.MaxClockSpeed)" -ForegroundColor Gray
                if ($cpu.L3CacheSize -ne " KB") { Write-Host "  L3 Cache: $($cpu.L3CacheSize)" -ForegroundColor Gray }
            }
        }
        
        # Memory
        if ($script:SystemInfo.Hardware.Memory) {
            Write-Host "`nMemory:" -ForegroundColor White
            $mem = $script:SystemInfo.Hardware.Memory
            if ($mem.TotalPhysicalMemory) { Write-Host "  Total Physical: $($mem.TotalPhysicalMemory) GB" -ForegroundColor Gray }
            if ($mem.AvailableMemoryGB) { Write-Host "  Available: $($mem.AvailableMemoryGB) GB" -ForegroundColor Gray }
            if ($mem.Modules) {
                Write-Host "  Memory Modules:" -ForegroundColor Gray
                foreach ($module in $mem.Modules) {
                    Write-Host "    $($module.BankLabel): $($module.Capacity) GB $($module.MemoryType) $($module.Speed) - $($module.Manufacturer)" -ForegroundColor DarkGray
                }
            }
        }
        
        # Storage
        if ($script:SystemInfo.Hardware.Storage) {
            Write-Host "`nStorage:" -ForegroundColor White
            $storage = $script:SystemInfo.Hardware.Storage
            if ($storage.PhysicalDrives) {
                Write-Host "  Physical Drives:" -ForegroundColor Gray
                foreach ($drive in $storage.PhysicalDrives) {
                    Write-Host "    $($drive.Model): $($drive.Size) GB ($($drive.InterfaceType)) - $($drive.Status)" -ForegroundColor DarkGray
                }
            }
            if ($storage.LogicalDisks) {
                Write-Host "  Logical Disks:" -ForegroundColor Gray
                foreach ($disk in $storage.LogicalDisks) {
                    $usageColor = if ($disk.PercentFree -lt 10) { "Red" } elseif ($disk.PercentFree -lt 20) { "Yellow" } else { "DarkGray" }
                    Write-Host "    $($disk.DeviceID) ($($disk.FileSystem)): $($disk.UsedSpace)/$($disk.Size) GB used ($($disk.PercentFree)% free)" -ForegroundColor $usageColor
                }
            }
        }
    }
    
    # System Configuration Information
    if ($script:SystemInfo.SystemConfiguration) {
        Write-Host "`nSYSTEM CONFIGURATION" -ForegroundColor Yellow
        Write-Host "-" * 40 -ForegroundColor Yellow
        
        # Operating System
        if ($script:SystemInfo.SystemConfiguration.OperatingSystem) {
            Write-Host "`nOperating System:" -ForegroundColor White
            $os = $script:SystemInfo.SystemConfiguration.OperatingSystem
            if ($os.Caption) { Write-Host "  OS: $($os.Caption)" -ForegroundColor Gray }
            if ($os.Version) { Write-Host "  Version: $($os.Version) (Build $($os.BuildNumber))" -ForegroundColor Gray }
            if ($os.OSArchitecture) { Write-Host "  Architecture: $($os.OSArchitecture)" -ForegroundColor Gray }
            if ($os.InstallDate) { Write-Host "  Installed: $($os.InstallDate)" -ForegroundColor Gray }
            if ($os.UptimeDays) { Write-Host "  Uptime: $($os.UptimeDays) days ($($os.UptimeHours) hours)" -ForegroundColor Gray }
            if ($os.Domain) { Write-Host "  Domain: $($os.Domain)" -ForegroundColor Gray }
        }
        
        # Network Configuration
        if ($script:SystemInfo.SystemConfiguration.Network) {
            Write-Host "`nNetwork Configuration:" -ForegroundColor White
            $network = $script:SystemInfo.SystemConfiguration.Network
            if ($network.Adapters) {
                Write-Host "  Network Adapters:" -ForegroundColor Gray
                foreach ($adapter in $network.Adapters) {
                    $statusColor = if ($adapter.ConnectionStatus -eq "Connected") { "Green" } else { "Yellow" }
                    Write-Host "    $($adapter.Name): $($adapter.ConnectionStatus) ($($adapter.Speed))" -ForegroundColor $statusColor
                }
            }
            if ($network.IPConfiguration) {
                Write-Host "  IP Configuration:" -ForegroundColor Gray
                foreach ($config in $network.IPConfiguration) {
                    Write-Host "    $($config.Description): DHCP=$($config.DHCPEnabled)" -ForegroundColor DarkGray
                }
            }
            if ($network.Shares) {
                Write-Host "  Network Shares: $($network.Shares.Count) shares" -ForegroundColor Gray
            }
        }
        
        # Security Information
        if ($script:SystemInfo.SystemConfiguration.Security) {
            Write-Host "`nSecurity:" -ForegroundColor White
            $security = $script:SystemInfo.SystemConfiguration.Security
            if ($security.WindowsDefender) {
                $defenderColor = if ($security.WindowsDefender.AntivirusEnabled) { "Green" } else { "Red" }
                Write-Host "  Windows Defender: $(if ($security.WindowsDefender.AntivirusEnabled) { 'Enabled' } else { 'Disabled' })" -ForegroundColor $defenderColor
                if ($security.WindowsDefender.RealTimeProtectionEnabled -ne $null) {
                    $rtpColor = if ($security.WindowsDefender.RealTimeProtectionEnabled) { "Green" } else { "Red" }
                    Write-Host "    Real-time Protection: $(if ($security.WindowsDefender.RealTimeProtectionEnabled) { 'Enabled' } else { 'Disabled' })" -ForegroundColor $rtpColor
                }
            }
            if ($security.WindowsFirewall) {
                Write-Host "  Windows Firewall:" -ForegroundColor Gray
                foreach ($profile in $security.WindowsFirewall.Keys) {
                    $firewallColor = if ($security.WindowsFirewall[$profile].Enabled) { "Green" } else { "Red" }
                    Write-Host "    $profile`: $(if ($security.WindowsFirewall[$profile].Enabled) { 'Enabled' } else { 'Disabled' })" -ForegroundColor $firewallColor
                }
            }
            if ($security.UserAccountControl) {
                $uacColor = if ($security.UserAccountControl.EnableLUA) { "Green" } else { "Red" }
                Write-Host "  UAC: $(if ($security.UserAccountControl.EnableLUA) { 'Enabled' } else { 'Disabled' })" -ForegroundColor $uacColor
            }
            if ($security.BitLocker) {
                Write-Host "  BitLocker Volumes:" -ForegroundColor Gray
                foreach ($volume in $security.BitLocker) {
                    $encryptionColor = if ($volume.ProtectionStatus -eq "On") { "Green" } else { "Yellow" }
                    Write-Host "    $($volume.MountPoint): $($volume.ProtectionStatus) ($($volume.EncryptionPercentage)%)" -ForegroundColor $encryptionColor
                }
            }
        }
    }
    
    # Show errors if any
    if ($script:Errors.Count -gt 0) {
        Write-Host "`nERRORS ENCOUNTERED" -ForegroundColor Red
        Write-Host "-" * 40 -ForegroundColor Red
        foreach ($error in $script:Errors) {
            Write-Host "[$($error.Category)] $($error.Message)" -ForegroundColor Red
        }
    }
    
    Write-Host "`n" -ForegroundColor White
    Write-Host "=" * 80 -ForegroundColor Cyan
    Write-Host ""
}

function Export-JSONOutput {
    Write-Log "Exporting JSON output" -Level 'Verbose'
    
    try {
        $outputData = @{
            GeneratedAt = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            SystemInfo = $script:SystemInfo
            Errors = $script:Errors
            ExecutionTime = (Get-Date) - $script:StartTime
        }
        
        $jsonOutput = $outputData | ConvertTo-Json -Depth 10
        $jsonFile = Join-Path $script:JsonOutputDir "SystemInfo-$(Get-Date -Format 'yyyyMMdd-HHmmss').json"
        
        $jsonOutput | Out-File -FilePath $jsonFile -Encoding UTF8
        Write-Log "JSON output saved to: $jsonFile" -Level 'Info'
    }
    catch {
        Add-SystemError -Category 'Output' -Message 'Failed to export JSON output' -ErrorRecord $_
    }
}

function Export-HTMLOutput {
    Write-Log "Exporting HTML output" -Level 'Verbose'
    
    try {
        $htmlFile = Join-Path $script:HtmlOutputDir "SystemInfo-$(Get-Date -Format 'yyyyMMdd-HHmmss').html"
        
        # HTML template with embedded CSS
        $htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Windows System Information Report</title>
    <style>
        body {
            font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
            line-height: 1.6;
            color: #333;
            max-width: 1200px;
            margin: 0 auto;
            padding: 20px;
            background-color: #f5f5f5;
        }
        .container {
            background-color: white;
            padding: 30px;
            border-radius: 10px;
            box-shadow: 0 0 20px rgba(0,0,0,0.1);
        }
        .header {
            text-align: center;
            border-bottom: 3px solid #0078d4;
            padding-bottom: 20px;
            margin-bottom: 30px;
        }
        .header h1 {
            color: #0078d4;
            margin: 0;
            font-size: 2.5em;
        }
        .header .subtitle {
            color: #666;
            margin-top: 10px;
            font-size: 1.1em;
        }
        .section {
            margin-bottom: 30px;
            border: 1px solid #e0e0e0;
            border-radius: 8px;
            overflow: hidden;
        }
        .section-header {
            background: linear-gradient(135deg, #0078d4, #106ebe);
            color: white;
            padding: 15px 20px;
            font-size: 1.3em;
            font-weight: bold;
            margin: 0;
        }
        .section-content {
            padding: 20px;
        }
        .subsection {
            margin-bottom: 20px;
            border-left: 4px solid #0078d4;
            padding-left: 15px;
        }
        .subsection h3 {
            color: #0078d4;
            margin-top: 0;
            margin-bottom: 10px;
            font-size: 1.2em;
        }
        .info-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(300px, 1fr));
            gap: 20px;
            margin-bottom: 15px;
        }
        .info-item {
            background-color: #f8f9fa;
            padding: 12px 15px;
            border-radius: 5px;
            border-left: 4px solid #28a745;
        }
        .info-item.warning {
            border-left-color: #ffc107;
        }
        .info-item.error {
            border-left-color: #dc3545;
        }
        .info-label {
            font-weight: bold;
            color: #495057;
            margin-bottom: 5px;
        }
        .info-value {
            color: #666;
        }
        .status-enabled {
            color: #28a745;
            font-weight: bold;
        }
        .status-disabled {
            color: #dc3545;
            font-weight: bold;
        }
        .status-warning {
            color: #ffc107;
            font-weight: bold;
        }
        .table {
            width: 100%;
            border-collapse: collapse;
            margin: 15px 0;
        }
        .table th, .table td {
            padding: 12px;
            text-align: left;
            border-bottom: 1px solid #ddd;
        }
        .table th {
            background-color: #f8f9fa;
            font-weight: bold;
            color: #495057;
        }
        .table tr:hover {
            background-color: #f5f5f5;
        }
        .errors {
            background-color: #f8d7da;
            border: 1px solid #f5c6cb;
            color: #721c24;
            padding: 15px;
            border-radius: 5px;
            margin-top: 20px;
        }
        .errors h3 {
            margin-top: 0;
            color: #721c24;
        }
        .footer {
            text-align: center;
            margin-top: 30px;
            padding-top: 20px;
            border-top: 1px solid #e0e0e0;
            color: #666;
            font-size: 0.9em;
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>Windows System Information Report</h1>
            <div class="subtitle">Generated on $(Get-Date -Format 'MMMM dd, yyyy at HH:mm:ss')</div>
        </div>
"@

        # Add Hardware Information section
        if ($script:SystemInfo.Hardware) {
            $htmlContent += @"
        <div class="section">
            <h2 class="section-header">Hardware Information</h2>
            <div class="section-content">
"@
            
            # Motherboard
            if ($script:SystemInfo.Hardware.Motherboard) {
                $mb = $script:SystemInfo.Hardware.Motherboard
                $htmlContent += @"
                <div class="subsection">
                    <h3>Motherboard</h3>
                    <div class="info-grid">
                        <div class="info-item">
                            <div class="info-label">System</div>
                            <div class="info-value">$($mb.SystemManufacturer) $($mb.SystemModel)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Board</div>
                            <div class="info-value">$($mb.Manufacturer) $($mb.Product) v$($mb.Version)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">BIOS</div>
                            <div class="info-value">$($mb.BIOS.Manufacturer) $($mb.BIOS.Version)</div>
                        </div>
                    </div>
                </div>
"@
            }
            
            # CPU
            if ($script:SystemInfo.Hardware.CPU -and $script:SystemInfo.Hardware.CPU.Processors) {
                $htmlContent += @"
                <div class="subsection">
                    <h3>Processor</h3>
"@
                foreach ($cpu in $script:SystemInfo.Hardware.CPU.Processors) {
                    $htmlContent += @"
                    <div class="info-grid">
                        <div class="info-item">
                            <div class="info-label">Name</div>
                            <div class="info-value">$($cpu.Name)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Architecture</div>
                            <div class="info-value">$($cpu.Architecture)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Cores/Threads</div>
                            <div class="info-value">$($cpu.NumberOfCores)/$($cpu.NumberOfLogicalProcessors)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Max Speed</div>
                            <div class="info-value">$($cpu.MaxClockSpeed)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">L3 Cache</div>
                            <div class="info-value">$($cpu.L3CacheSize)</div>
                        </div>
                    </div>
"@
                }
                $htmlContent += "</div>"
            }
            
            # Memory
            if ($script:SystemInfo.Hardware.Memory) {
                $mem = $script:SystemInfo.Hardware.Memory
                $htmlContent += @"
                <div class="subsection">
                    <h3>Memory</h3>
                    <div class="info-grid">
                        <div class="info-item">
                            <div class="info-label">Total Physical Memory</div>
                            <div class="info-value">$($mem.TotalPhysicalMemory) GB</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Available Memory</div>
                            <div class="info-value">$($mem.AvailableMemoryGB) GB</div>
                        </div>
                    </div>
"@
                
                if ($mem.Modules) {
                    $htmlContent += @"
                    <table class="table">
                        <thead>
                            <tr>
                                <th>Bank</th>
                                <th>Capacity</th>
                                <th>Type</th>
                                <th>Speed</th>
                                <th>Manufacturer</th>
                            </tr>
                        </thead>
                        <tbody>
"@
                    foreach ($module in $mem.Modules) {
                        $htmlContent += @"
                            <tr>
                                <td>$($module.BankLabel)</td>
                                <td>$($module.Capacity) GB</td>
                                <td>$($module.MemoryType)</td>
                                <td>$($module.Speed)</td>
                                <td>$($module.Manufacturer)</td>
                            </tr>
"@
                    }
                    $htmlContent += @"
                        </tbody>
                    </table>
"@
                }
                $htmlContent += "</div>"
            }
            
            # Storage
            if ($script:SystemInfo.Hardware.Storage) {
                $storage = $script:SystemInfo.Hardware.Storage
                $htmlContent += @"
                <div class="subsection">
                    <h3>Storage</h3>
"@
                
                if ($storage.PhysicalDrives) {
                    $htmlContent += @"
                    <h4>Physical Drives</h4>
                    <table class="table">
                        <thead>
                            <tr>
                                <th>Model</th>
                                <th>Size</th>
                                <th>Interface</th>
                                <th>Status</th>
                            </tr>
                        </thead>
                        <tbody>
"@
                    foreach ($drive in $storage.PhysicalDrives) {
                        $htmlContent += @"
                            <tr>
                                <td>$($drive.Model)</td>
                                <td>$($drive.Size) GB</td>
                                <td>$($drive.InterfaceType)</td>
                                <td>$($drive.Status)</td>
                            </tr>
"@
                    }
                    $htmlContent += "</tbody></table>"
                }
                
                if ($storage.LogicalDisks) {
                    $htmlContent += @"
                    <h4>Logical Disks</h4>
                    <table class="table">
                        <thead>
                            <tr>
                                <th>Drive</th>
                                <th>File System</th>
                                <th>Size</th>
                                <th>Used</th>
                                <th>Free</th>
                                <th>% Free</th>
                            </tr>
                        </thead>
                        <tbody>
"@
                    foreach ($disk in $storage.LogicalDisks) {
                        $warningClass = if ($disk.PercentFree -lt 10) { "error" } elseif ($disk.PercentFree -lt 20) { "warning" } else { "" }
                        $htmlContent += @"
                            <tr class="$warningClass">
                                <td>$($disk.DeviceID)</td>
                                <td>$($disk.FileSystem)</td>
                                <td>$($disk.Size) GB</td>
                                <td>$($disk.UsedSpace) GB</td>
                                <td>$($disk.FreeSpace) GB</td>
                                <td>$($disk.PercentFree)%</td>
                            </tr>
"@
                    }
                    $htmlContent += "</tbody></table>"
                }
                
                $htmlContent += "</div>"
            }
            
            $htmlContent += "</div></div>"
        }

        # Add System Configuration section
        if ($script:SystemInfo.SystemConfiguration) {
            $htmlContent += @"
        <div class="section">
            <h2 class="section-header">System Configuration</h2>
            <div class="section-content">
"@
            
            # Operating System
            if ($script:SystemInfo.SystemConfiguration.OperatingSystem) {
                $os = $script:SystemInfo.SystemConfiguration.OperatingSystem
                $htmlContent += @"
                <div class="subsection">
                    <h3>Operating System</h3>
                    <div class="info-grid">
                        <div class="info-item">
                            <div class="info-label">OS</div>
                            <div class="info-value">$($os.Caption)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Version</div>
                            <div class="info-value">$($os.Version) (Build $($os.BuildNumber))</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Architecture</div>
                            <div class="info-value">$($os.OSArchitecture)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Install Date</div>
                            <div class="info-value">$($os.InstallDate)</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Uptime</div>
                            <div class="info-value">$($os.UptimeDays) days</div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Domain</div>
                            <div class="info-value">$($os.Domain)</div>
                        </div>
                    </div>
                </div>
"@
            }
            
            # Network
            if ($script:SystemInfo.SystemConfiguration.Network) {
                $network = $script:SystemInfo.SystemConfiguration.Network
                $htmlContent += @"
                <div class="subsection">
                    <h3>Network Configuration</h3>
"@
                
                if ($network.Adapters) {
                    $htmlContent += @"
                    <h4>Network Adapters</h4>
                    <table class="table">
                        <thead>
                            <tr>
                                <th>Name</th>
                                <th>Status</th>
                                <th>Speed</th>
                            </tr>
                        </thead>
                        <tbody>
"@
                    foreach ($adapter in $network.Adapters) {
                        $statusClass = if ($adapter.ConnectionStatus -eq "Connected") { "status-enabled" } else { "status-warning" }
                        $htmlContent += @"
                            <tr>
                                <td>$($adapter.Name)</td>
                                <td><span class="$statusClass">$($adapter.ConnectionStatus)</span></td>
                                <td>$($adapter.Speed)</td>
                            </tr>
"@
                    }
                    $htmlContent += "</tbody></table>"
                }
                
                $htmlContent += "</div>"
            }
            
            # Security
            if ($script:SystemInfo.SystemConfiguration.Security) {
                $security = $script:SystemInfo.SystemConfiguration.Security
                $htmlContent += @"
                <div class="subsection">
                    <h3>Security</h3>
                    <div class="info-grid">
"@
                
                if ($security.WindowsDefender) {
                    $defenderClass = if ($security.WindowsDefender.AntivirusEnabled) { "status-enabled" } else { "status-disabled" }
                    $rtpClass = if ($security.WindowsDefender.RealTimeProtectionEnabled) { "status-enabled" } else { "status-disabled" }
                    $htmlContent += @"
                        <div class="info-item">
                            <div class="info-label">Windows Defender</div>
                            <div class="info-value"><span class="$defenderClass">$(if ($security.WindowsDefender.AntivirusEnabled) { 'Enabled' } else { 'Disabled' })</span></div>
                        </div>
                        <div class="info-item">
                            <div class="info-label">Real-time Protection</div>
                            <div class="info-value"><span class="$rtpClass">$(if ($security.WindowsDefender.RealTimeProtectionEnabled) { 'Enabled' } else { 'Disabled' })</span></div>
                        </div>
"@
                }
                
                if ($security.UserAccountControl) {
                    $uacClass = if ($security.UserAccountControl.EnableLUA) { "status-enabled" } else { "status-disabled" }
                    $htmlContent += @"
                        <div class="info-item">
                            <div class="info-label">User Account Control</div>
                            <div class="info-value"><span class="$uacClass">$(if ($security.UserAccountControl.EnableLUA) { 'Enabled' } else { 'Disabled' })</span></div>
                        </div>
"@
                }
                
                $htmlContent += "</div>"
                
                if ($security.WindowsFirewall) {
                    $htmlContent += @"
                    <h4>Windows Firewall</h4>
                    <div class="info-grid">
"@
                    foreach ($profile in $security.WindowsFirewall.Keys) {
                        $firewallClass = if ($security.WindowsFirewall[$profile].Enabled) { "status-enabled" } else { "status-disabled" }
                        $htmlContent += @"
                        <div class="info-item">
                            <div class="info-label">$profile Profile</div>
                            <div class="info-value"><span class="$firewallClass">$(if ($security.WindowsFirewall[$profile].Enabled) { 'Enabled' } else { 'Disabled' })</span></div>
                        </div>
"@
                    }
                    $htmlContent += "</div>"
                }
                
                $htmlContent += "</div>"
            }
            
            $htmlContent += "</div></div>"
        }

        # Add errors section if any
        if ($script:Errors.Count -gt 0) {
            $htmlContent += @"
        <div class="errors">
            <h3>Errors Encountered</h3>
            <ul>
"@
            foreach ($error in $script:Errors) {
                $htmlContent += "<li>[$($error.Category)] $($error.Message)</li>"
            }
            $htmlContent += "</ul></div>"
        }

        # Footer
        $executionTime = (Get-Date) - $script:StartTime
        $htmlContent += @"
        <div class="footer">
            <p>Report generated in $([math]::Round($executionTime.TotalSeconds, 2)) seconds</p>
            <p>Windows System Information Collection Script</p>
        </div>
    </div>
</body>
</html>
"@

        $htmlContent | Out-File -FilePath $htmlFile -Encoding UTF8
        Write-Log "HTML output saved to: $htmlFile" -Level 'Info'
    }
    catch {
        Add-SystemError -Category 'Output' -Message 'Failed to export HTML output' -ErrorRecord $_
    }
}

function Export-CSVOutput {
    Write-Log "Exporting CSV output" -Level 'Verbose'
    
    try {
        $csvFile = Join-Path $script:CsvOutputDir "SystemInfo-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
        
        # Create a flattened array for CSV export
        $csvData = @()
        
        # Add hardware information
        if ($script:SystemInfo.Hardware) {
            if ($script:SystemInfo.Hardware.CPU -and $script:SystemInfo.Hardware.CPU.Processors) {
                foreach ($cpu in $script:SystemInfo.Hardware.CPU.Processors) {
                    $csvData += [PSCustomObject]@{
                        Category = "Hardware"
                        SubCategory = "CPU"
                        Name = $cpu.Name
                        Details = "$($cpu.Architecture) - $($cpu.NumberOfCores) cores/$($cpu.NumberOfLogicalProcessors) threads - $($cpu.MaxClockSpeed)"
                    }
                }
            }
            
            if ($script:SystemInfo.Hardware.Memory -and $script:SystemInfo.Hardware.Memory.Modules) {
                foreach ($module in $script:SystemInfo.Hardware.Memory.Modules) {
                    $csvData += [PSCustomObject]@{
                        Category = "Hardware"
                        SubCategory = "Memory"
                        Name = $module.BankLabel
                        Details = "$($module.Capacity) GB $($module.MemoryType) $($module.Speed) - $($module.Manufacturer)"
                    }
                }
            }
            
            if ($script:SystemInfo.Hardware.Storage -and $script:SystemInfo.Hardware.Storage.PhysicalDrives) {
                foreach ($drive in $script:SystemInfo.Hardware.Storage.PhysicalDrives) {
                    $csvData += [PSCustomObject]@{
                        Category = "Hardware"
                        SubCategory = "Storage"
                        Name = $drive.Model
                        Details = "$($drive.Size) GB $($drive.InterfaceType) - $($drive.Status)"
                    }
                }
            }
        }
        
        # Add system configuration
        if ($script:SystemInfo.SystemConfiguration) {
            if ($script:SystemInfo.SystemConfiguration.OperatingSystem) {
                $os = $script:SystemInfo.SystemConfiguration.OperatingSystem
                $csvData += [PSCustomObject]@{
                    Category = "System"
                    SubCategory = "Operating System"
                    Name = $os.Caption
                    Details = "Version: $($os.Version) Build: $($os.BuildNumber) Uptime: $($os.UptimeDays) days"
                }
            }
            
            if ($script:SystemInfo.SystemConfiguration.Network -and $script:SystemInfo.SystemConfiguration.Network.Adapters) {
                foreach ($adapter in $script:SystemInfo.SystemConfiguration.Network.Adapters) {
                    $csvData += [PSCustomObject]@{
                        Category = "Network"
                        SubCategory = "Adapter"
                        Name = $adapter.Name
                        Details = "$($adapter.ConnectionStatus) - $($adapter.Speed)"
                    }
                }
            }
        }
        
        $csvData | Export-Csv -Path $csvFile -NoTypeInformation
        Write-Log "CSV output saved to: $csvFile" -Level 'Info'
    }
    catch {
        Add-SystemError -Category 'Output' -Message 'Failed to export CSV output' -ErrorRecord $_
    }
}

# Script entry point
if ($MyInvocation.InvocationName -ne '.') {
    Start-SystemInfoCollection
}