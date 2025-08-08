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
    Write-Log "System configuration collection - placeholder" -Level 'Info'
    # TODO: Implement system configuration collection functions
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
    
    # TODO: Implement other output formats (HTML, CSV, Text)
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

# Script entry point
if ($MyInvocation.InvocationName -ne '.') {
    Start-SystemInfoCollection
}