# Wayback Scanner

Multi-tool URL collection and JavaScript analysis scanner for security reconnaissance.

## Features

- **Multi-tool URL Collection**: Aggregates URLs from waybackurls, gau, and waymore
- **Parallel Processing**: Processes multiple domains concurrently with all tools running in parallel
- **Organized Output**: Domain-specific subdirectories with categorized results
- **JS Analysis**: Optional JavaScript file analysis with xnLinkFinder
- **Flexible Tool Selection**: Disable specific tools based on your needs
- **Verbose Reporting**: Real-time statistics showing per-tool findings

## Installation

### Prerequisites

Install at least one URL collection tool:

```bash
# waybackurls
go install github.com/tomnomnom/waybackurls@latest

# gau
go install github.com/lc/gau/v2/cmd/gau@latest

# waymore
pip install waymore
```

Optional for JS analysis:

```bash
# xnLinkFinder
pip install xnLinkFinder
```

### Setup

```bash
git clone https://github.com/DFC302/waybackscanner.git
cd waybackscanner
chmod +x wayback_scanner.sh
```

## Usage

### Basic Usage

```bash
# Process domains from file
cat domains.txt | ./wayback_scanner.sh

# Process single domain
echo "example.com" | ./wayback_scanner.sh
```

### Advanced Options

```bash
# Custom output directory with verbose reporting
cat domains.txt | ./wayback_scanner.sh --verbose --output-dir ~/recon/results

# Disable specific tools
cat domains.txt | ./wayback_scanner.sh --disable gau,waymore

# Enable JavaScript analysis
cat domains.txt | ./wayback_scanner.sh --jsanalysis

# Combine all options
cat domains.txt | ./wayback_scanner.sh \
  --verbose \
  --output-dir ~/recon/targets \
  --disable waymore \
  --jsanalysis
```

## Output Structure

```
./results/
├── example_com/
│   ├── wayback_example_com.all                  # All unique URLs from all tools
│   ├── wayback_example_com.jsfiles              # Extracted JavaScript URLs
│   ├── xnl_api_example_com_output.txt           # Endpoints from JS analysis
│   ├── xnl_api_example_com_parameters.txt       # Parameters from JS analysis
│   ├── xnl_cdn_example_com_output.txt
│   └── xnl_cdn_example_com_parameters.txt
├── another_domain_com/
│   └── ...
└── wayback_errors.log                           # Error log (if any errors occurred)
```

## Command-Line Options

| Option | Description |
|--------|-------------|
| `--output-dir <path>` | Directory to store results (default: `./results`) |
| `--verbose` | Show detailed progress and per-tool statistics |
| `--disable <tools>` | Comma-separated list of tools to disable (waybackurls, gau, waymore) |
| `--jsanalysis` | Enable JavaScript file analysis with xnLinkFinder |
| `-h, --help` | Show help message |

## Examples

### Example 1: Basic Scan

```bash
echo "bugbounty.com" | ./wayback_scanner.sh --verbose
```

Output:
```
Tools validated: waybackurls, gau, waymore
Loaded 1 domains to process
Processing: bugbounty.com
waybackurls completed for bugbounty.com: 1247 URLs found
gau completed for bugbounty.com: 892 URLs found
waymore completed for bugbounty.com: 2103 URLs found
Merged and deduplicated: 3456 unique URLs
Extracted 127 JS files for bugbounty.com
Completed: bugbounty.com (3456 unique URLs found)
```

### Example 2: JS Analysis

```bash
echo "api.example.com" | ./wayback_scanner.sh --jsanalysis --verbose
```

Additional output:
```
xnLinkFinder [api.example.com]: 45 endpoints, 23 parameters
xnLinkFinder [cdn.example.com]: 12 endpoints, 8 parameters
```

### Example 3: Selective Tool Usage

```bash
# Use only waybackurls and gau
cat targets.txt | ./wayback_scanner.sh --disable waymore
```

## Configuration

### Concurrency

Default: 2 domains processed concurrently. Modify `MAX_CONCURRENT_DOMAINS` in the script to adjust.

### Tool Discovery

Tools are discovered automatically via PATH. Ensure tools are installed and accessible:

```bash
which waybackurls gau waymore xnLinkFinder
```

## Troubleshooting

### Tool Not Found Errors

```bash
# Verify tool installation
which waybackurls
which gau
which waymore

# Check PATH
echo $PATH

# Install missing tools (see Installation section)
```

### Permission Errors

```bash
# Make script executable
chmod +x wayback_scanner.sh

# Check output directory permissions
mkdir -p ./results
ls -ld ./results
```

### Rate Limiting

Some tools (especially waymore and gau) may encounter rate limiting from external APIs. The script handles this gracefully by logging errors and continuing with other tools.

## Contributing

Contributions welcome! Please open issues or pull requests on GitHub.

## License

This project is open source. Check repository for license details.

## Credits

This tool integrates the following amazing projects:

- [waybackurls](https://github.com/tomnomnom/waybackurls) by @TomNomNom
- [gau](https://github.com/lc/gau) by @lc
- [waymore](https://github.com/xnl-h4ck3r/waymore) by @xnl-h4ck3r
- [xnLinkFinder](https://github.com/xnl-h4ck3r/xnLinkFinder) by @xnl-h4ck3r

## Author

@DFC302
