# Windows System Information Collection Script

A comprehensive PowerShell-based diagnostic tool for Windows systems, similar to Linux's `dmesg` and other system diagnostic utilities. This tool is designed for defensive security and system administration purposes.

## 🎯 Project Overview

This project creates a comprehensive system information collection tool that gathers detailed hardware, system configuration, driver, and event log information from Windows machines for debugging and troubleshooting purposes.

## 📁 Project Structure

```
pc-information/
├── src/                    # Source code
│   └── Get-SystemInfo.ps1  # Main PowerShell script
├── docs/                   # Documentation
│   ├── CLAUDE.md          # Claude Code guidance
│   ├── TASKS.md           # Project task checklist
│   └── *.pdf              # Project planning documents
├── logs/                   # Execution logs
├── output/                 # Generated reports
│   ├── json/              # JSON format outputs
│   ├── html/              # HTML format outputs (future)
│   └── csv/               # CSV format outputs (future)
├── .gitignore             # Git ignore rules
└── README.md              # This file
```

## 🚀 Quick Start

### Prerequisites
- Windows 10/11 or Windows Server
- PowerShell 5.1 or higher
- Local Administrator privileges (recommended for full information access)

### Basic Usage

1. **Console Output (Default)**
   ```powershell
   .\src\Get-SystemInfo.ps1
   ```

2. **JSON Output**
   ```powershell
   .\src\Get-SystemInfo.ps1 -OutputFormat JSON
   ```

3. **Multiple Output Formats**
   ```powershell
   .\src\Get-SystemInfo.ps1 -OutputFormat All
   ```

4. **Verbose Logging**
   ```powershell
   .\src\Get-SystemInfo.ps1 -LogLevel Verbose
   ```

### Advanced Usage

```powershell
# Remote system collection
.\src\Get-SystemInfo.ps1 -RemoteComputer "SERVER01" -OutputFormat JSON

# Include sensitive information
.\src\Get-SystemInfo.ps1 -IncludeSensitive -OutputFormat All

# Custom timeout for slow systems
.\src\Get-SystemInfo.ps1 -TimeoutSeconds 60 -LogLevel Verbose
```

## 🔍 Collected Information

### Hardware Information
- **Motherboard**: Model, manufacturer, BIOS/UEFI details
- **CPU**: Processor details, cores/threads, cache sizes, features
- **Memory**: Total/available RAM, memory modules, speeds, types
- **Storage**: Physical drives, logical disks, health status, usage

### System Configuration (Planned)
- Operating system details and features
- Network configuration
- Security settings (Windows Defender, Firewall, BitLocker)

### Drivers and Devices (Planned)
- Device Manager information
- Driver versions and status
- Problem devices identification

### System Logs and Events (Planned)
- Critical system events
- Hardware failure events
- Boot-related information

## 📊 Output Formats

- **Console**: Formatted, color-coded display with real-time information
- **JSON**: Machine-readable structured data for automation
- **HTML**: Human-readable reports with styling (planned)
- **CSV**: Tabular data for analysis (planned)

## 🔒 Security Features

- **Sensitive Information Redaction**: Serial numbers and other sensitive data can be excluded
- **Execution Logging**: Comprehensive audit trail of script execution
- **Error Handling**: Graceful handling of access denied and timeout scenarios
- **Non-Destructive**: Read-only operations, no system modifications

## 📈 Project Status

**Current Phase**: Phase 1 - Core Data Collection ✅

### ✅ Completed Features
- [x] Main PowerShell script with full parameter support
- [x] Comprehensive hardware information collection
- [x] Robust logging and error handling framework
- [x] Console and JSON output formats
- [x] Security-focused design with sensitive data protection
- [x] Performance optimization (2-second execution time)

### 🚧 Planned Features (Next Phases)
- [ ] System configuration collection
- [ ] Driver and device information
- [ ] Event log analysis
- [ ] HTML and CSV output formats
- [ ] Health analysis and recommendations
- [ ] Remote collection capabilities
- [ ] Baseline comparison features

## 💻 Development

### Requirements
- PowerShell 5.1+
- Windows Management Instrumentation (WMI) access
- Optional: Administrator privileges for complete information

### Architecture
The script uses a modular approach with:
- WMI/CIM queries with automatic fallback
- Timeout protection for slow queries
- Structured data collection into PowerShell objects
- Multiple output format support

## 🤝 Contributing

This project follows a structured development approach with comprehensive task tracking. See `docs/TASKS.md` for the complete project roadmap and current status.

## 📝 License

This project is designed for defensive security and system administration use cases only.

## 🔗 Links

- [Project Planning Document](docs/Windows%20System%20Information%20Collection%20Script%20Plan.pdf)
- [Development Tasks](docs/TASKS.md)
- [Claude Code Guidance](docs/CLAUDE.md)