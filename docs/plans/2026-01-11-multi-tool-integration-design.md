# Enhanced Wayback Scanner: Multi-Tool Integration Design

**Date**: 2026-01-11
**Status**: Approved
**Language**: Bash

## Overview

This design enhances the existing wayback_scanner.sh to integrate multiple URL collection tools (waybackurls, gau, waymore) and optional JavaScript analysis (xnLinkFinder). The enhancement maintains parallel execution for speed while adding organized output structure, flexible tool selection, and comprehensive JS endpoint discovery.

## Architecture

### High-Level Data Flow

```
Input domains → Parallel domain processing (max 2) →
  ├─ waybackurls ┐
  ├─ gau         ├─→ Merge → Dedupe → wayback_domain.all
  └─ waymore     ┘                  ↓
                            Extract JS (\.js(\?|$)) → wayback_domain.jsfiles
                                     ↓
                            [if --jsanalysis enabled]
                                     ↓
                     Group by subdomain → Run xnLinkFinder per subdomain →
                        xnl_subdomain_output.txt, xnl_subdomain_parameters.txt
```

### Tool Roles

- **waybackurls**: Collect URLs from Wayback Machine
- **gau**: Collect URLs from multiple sources (Wayback, Common Crawl, Alien Vault, URLScan)
- **waymore**: Collect URLs from all sources (Wayback, Common Crawl, Alien Vault, URLScan, VirusTotal, IntelX)
- **xnLinkFinder**: Analyze JS files to discover hidden endpoints and parameters (only when --jsanalysis enabled)

### Parallelism Model

- **Domain-level concurrency**: Max 2 domains processed simultaneously (unchanged)
- **Tool-level concurrency**: All enabled URL collection tools run in parallel per domain (up to 3)
- **Peak processes**: 6 total (2 domains × 3 tools)

## Directory Structure

### Default Output (--output-dir not specified)

```
./results/
├── example_com/
│   ├── wayback_example_com.all                  # All unique URLs from all tools
│   ├── wayback_example_com.jsfiles              # Extracted JS URLs only
│   ├── xnl_api_example_com_output.txt           # [if --jsanalysis] Endpoints
│   ├── xnl_api_example_com_parameters.txt       # [if --jsanalysis] Parameters
│   ├── xnl_cdn_example_com_output.txt
│   └── xnl_cdn_example_com_parameters.txt
├── another_domain_com/
│   └── ...
└── wayback_errors.log                            # Global error log
```

### Custom Output (--output-dir /path/to/output)

```
/path/to/output/
├── example_com/
│   └── [same structure as above]
└── wayback_errors.log
```

### File Naming Conventions

- **Domain sanitization**: Replace `.` with `_` (example.com → example_com)
- **All URLs**: `wayback_<sanitized_domain>.all`
- **JS files**: `wayback_<sanitized_domain>.jsfiles`
- **xnLinkFinder outputs**: `xnl_<sanitized_subdomain>_output.txt` and `xnl_<sanitized_subdomain>_parameters.txt`

### Temporary Files (cleaned up after processing)

- `<sanitized_domain>_waybackurls.tmp` - Raw waybackurls output
- `<sanitized_domain>_gau.tmp` - Raw gau output
- `<sanitized_domain>_waymore.tmp` - Raw waymore output
- `js_<sanitized_subdomain>.tmp` - JS URLs grouped by subdomain

## Command-Line Interface

### New Flags

```bash
--output-dir <path>        # Directory to store results (default: ./results)
--verbose                  # Show per-tool findings count as each completes
--disable <tool1,tool2>    # Disable specific tools (waybackurls,gau,waymore)
                          # At least one URL collection tool must remain enabled
--jsanalysis              # Enable JS file analysis with xnLinkFinder
```

### Usage Examples

```bash
# Basic usage with all tools
cat domains.txt | ./wayback_scanner.sh

# Verbose output with custom directory
cat domains.txt | ./wayback_scanner.sh --verbose --output-dir ~/recon/targets

# Disable waymore, enable JS analysis
cat domains.txt | ./wayback_scanner.sh --disable waymore --jsanalysis

# Only use waybackurls with JS analysis
cat domains.txt | ./wayback_scanner.sh --disable gau,waymore --jsanalysis --verbose
```

### Validation Rules

1. Cannot disable all URL collection tools (error and exit)
2. At least one URL collection tool must be available
3. xnLinkFinder only validated if --jsanalysis is used
4. --output-dir must be writable (create if doesn't exist)
5. Tool names in --disable must be valid (waybackurls, gau, or waymore)

## Tool Detection and Validation

### Discovery Strategy

Use `command -v` to find tools in PATH instead of hardcoded paths:

```bash
find_tool() {
    local tool_name="$1"
    command -v "$tool_name" 2>/dev/null
}

WAYBACKURLS_BIN=$(find_tool "waybackurls")
GAU_BIN=$(find_tool "gau")
WAYMORE_BIN=$(find_tool "waymore")
XNLINKFINDER_BIN=$(find_tool "xnLinkFinder")
```

### Validation Flow

1. **Parse --disable flag** → Build list of enabled tools
2. **Check at least one tool enabled** → Error if user disabled all tools
3. **Validate enabled URL collection tools** → Error if ALL enabled tools are missing
4. **Validate xnLinkFinder** → Only if --jsanalysis is specified, error if missing

### Error Conditions

- **FATAL**: No URL collection tools available after filtering disabled/missing tools
- **FATAL**: --jsanalysis specified but xnLinkFinder not found
- **FATAL**: User disabled all tools via --disable
- **WARNING**: Some tools missing but at least one available (continue with available tools)

## Per-Domain Processing

### Execution Flow

```bash
process_domain() {
    domain="$1"
    output_dir="$2"

    # 1. Create domain subdirectory
    domain_dir="${output_dir}/${sanitized_domain}"
    mkdir -p "$domain_dir"

    # 2. Launch enabled tools in parallel
    pids=()

    [[ $WAYBACKURLS_ENABLED ]] && {
        run_waybackurls "$domain" "$domain_dir" &
        pids+=($!)
    }

    [[ $GAU_ENABLED ]] && {
        run_gau "$domain" "$domain_dir" &
        pids+=($!)
    }

    [[ $WAYMORE_ENABLED ]] && {
        run_waymore "$domain" "$domain_dir" &
        pids+=($!)
    }

    # 3. Wait for all tools to complete
    for pid in "${pids[@]}"; do
        wait "$pid"
    done

    # 4. Merge and deduplicate results
    merge_and_deduplicate "$domain_dir"

    # 5. Extract JS files
    extract_js_files "$domain_dir"

    # 6. Optional: JS analysis
    [[ $JSANALYSIS_ENABLED ]] && analyze_js_files "$domain_dir"
}
```

### Tool Execution Functions

Each tool writes to a temporary file:

```bash
run_waybackurls() {
    local domain="$1"
    local domain_dir="$2"
    local tmp_file="${domain_dir}/${sanitized_domain}_waybackurls.tmp"
    local stderr_file=$(mktemp)

    if echo "$domain" | "$WAYBACKURLS_BIN" > "$tmp_file" 2>"$stderr_file"; then
        local count=$(wc -l < "$tmp_file")
        [[ $VERBOSE ]] && echo "waybackurls completed for $domain: $count URLs found"
        rm -f "$stderr_file"
    else
        log_error "$domain" "waybackurls" "Exit code $?, stderr: $(cat "$stderr_file")"
        rm -f "$stderr_file"
    fi
}
```

Similar functions for `run_gau()` and `run_waymore()`.

### Merge and Deduplication

```bash
merge_and_deduplicate() {
    local domain_dir="$1"
    local all_file="${domain_dir}/wayback_${sanitized_domain}.all"

    # Concatenate all tmp files
    cat "${domain_dir}"/*_*.tmp 2>/dev/null | sort -u > "$all_file"

    # Cleanup tmp files
    rm -f "${domain_dir}"/*_*.tmp

    local count=$(wc -l < "$all_file")
    [[ $VERBOSE ]] && echo "Merged and deduplicated: $count unique URLs"
}
```

## JS File Extraction

### Pattern Matching

Extract URLs ending in `.js` or `.js?` (with query parameters):

```bash
extract_js_files() {
    local domain_dir="$1"
    local all_file="${domain_dir}/wayback_${sanitized_domain}.all"
    local js_file="${domain_dir}/wayback_${sanitized_domain}.jsfiles"

    # Pattern: \.js(\?|$) matches .js at end or .js followed by ?
    grep -E '\.js(\?|$)' "$all_file" > "$js_file" 2>/dev/null || true

    local js_count=$(wc -l < "$js_file" 2>/dev/null || echo 0)
    [[ $VERBOSE ]] && echo "Extracted $js_count JS files for $domain"
}
```

### Examples Matched

- ✅ `https://example.com/app.js`
- ✅ `https://api.example.com/bundle.js?v=1.2.3`
- ✅ `https://cdn.example.com/main.js?hash=abc123&t=456`
- ❌ `https://example.com/app.json` (not .js)
- ❌ `https://example.com/js/config` (no .js extension)

## JS Analysis with xnLinkFinder

### Grouping by Subdomain

When analyzing JS files from an apex domain (e.g., example.com), JS files may come from multiple subdomains (api.example.com, cdn.example.com, etc.). Group them by subdomain for proper scoping:

```bash
analyze_js_files() {
    local domain_dir="$1"
    local js_file="${domain_dir}/wayback_${sanitized_domain}.jsfiles"

    # Skip if no JS files
    [[ ! -s "$js_file" ]] && return

    # Group JS URLs by subdomain
    declare -A domain_files

    while IFS= read -r url; do
        subdomain=$(extract_domain_from_url "$url")
        sanitized_sub=$(sanitize_domain "$subdomain")

        echo "$url" >> "${domain_dir}/js_${sanitized_sub}.tmp"
        domain_files["$sanitized_sub"]="$subdomain"
    done < "$js_file"

    # Run xnLinkFinder separately for each subdomain
    for sanitized_sub in "${!domain_files[@]}"; do
        run_xnlinkfinder_for_subdomain "$sanitized_sub" "${domain_files[$sanitized_sub]}" "$domain_dir"
    done
}
```

### Running xnLinkFinder per Subdomain

```bash
run_xnlinkfinder_for_subdomain() {
    local sanitized_sub="$1"
    local subdomain="$2"
    local domain_dir="$3"

    local js_list="${domain_dir}/js_${sanitized_sub}.tmp"
    local output_file="${domain_dir}/xnl_${sanitized_sub}_output.txt"
    local params_file="${domain_dir}/xnl_${sanitized_sub}_parameters.txt"

    # Run xnLinkFinder with scope filter
    "$XNLINKFINDER_BIN" -i "$js_list" \
                       -sf "$subdomain" \
                       -o "$output_file" \
                       -op "$params_file" \
                       2>> "$ERROR_LOG"

    # Cleanup temp file
    rm -f "$js_list"

    # Verbose output
    if [[ $VERBOSE ]]; then
        local endpoint_count=$(wc -l < "$output_file" 2>/dev/null || echo 0)
        local param_count=$(wc -l < "$params_file" 2>/dev/null || echo 0)
        echo "xnLinkFinder [$subdomain]: $endpoint_count endpoints, $param_count parameters"
    fi
}
```

### Domain Extraction from URL

```bash
extract_domain_from_url() {
    local url="$1"
    # Extract host portion from URL
    # http://example.com/path → example.com
    # https://api.example.com/file.js?v=1 → api.example.com
    echo "$url" | sed -E 's|^[^/]*//([^/]+).*|\1|'
}
```

## Verbose Output and Reporting

### With --verbose Flag

Real-time statistics as each tool completes:

```
Processing: example.com
waybackurls completed for example.com: 1,247 URLs found
gau completed for example.com: 892 URLs found
waymore completed for example.com: 2,103 URLs found
Merged and deduplicated: 3,456 unique URLs
Extracted 127 JS files for example.com
xnLinkFinder [api.example.com]: 45 endpoints, 23 parameters
xnLinkFinder [cdn.example.com]: 12 endpoints, 8 parameters
xnLinkFinder [example.com]: 67 endpoints, 31 parameters
Completed: example.com
```

### Without --verbose (Default)

Minimal progress output:

```
Processing: example.com
Completed: example.com (3,456 unique URLs found)
```

## Error Handling

### Strategy

1. **Graceful degradation**: Individual tool failures don't stop processing
2. **Comprehensive logging**: All errors logged to wayback_errors.log
3. **Continue processing**: If some tools fail, continue with successful ones
4. **Fatal errors only for critical issues**: No tools available, missing required tools

### Error Log Format

```
2026-01-11 10:23:45 - example.com - waymore - Exit code 1, stderr: Rate limit exceeded
2026-01-11 10:24:12 - example.com - xnLinkFinder - Exit code 2, stderr: Invalid scope filter
```

### Error Scenarios

| Scenario | Behavior |
|----------|----------|
| Single tool fails for domain | Log error, continue with other tools |
| All tools fail for domain | Log error, create empty .all file, skip JS extraction, continue to next domain |
| JS extraction yields no files | Skip xnLinkFinder, continue |
| xnLinkFinder fails for subdomain | Log error, continue with other subdomains |
| No URL collection tools available | FATAL: Exit with error message |
| --jsanalysis but xnLinkFinder missing | FATAL: Exit with error message |
| Cannot create output directory | FATAL: Exit with error message |
| All tools disabled via --disable | FATAL: Exit with error message |

## Implementation Considerations

### Waymore Integration

Waymore has different modes (-mode U for URLs, -mode R for responses, -mode B for both). For this integration:

- Use `-mode U` (URLs only) to avoid downloading archived responses
- This makes waymore behave like waybackurls/gau (URL collection only)
- Example: `waymore -i example.com -mode U -oU /path/to/output.txt`

### Tool-Specific Options

Each tool will use sensible defaults:

- **waybackurls**: No special flags (just pipe domain)
- **gau**: Use `--subs` flag to include subdomains
- **waymore**: Use `-mode U` for URLs only, default sources enabled

### Backwards Compatibility

The script maintains backwards compatibility:

- Running without new flags behaves similarly to current version (but with waymore added)
- Default output location changed to `./results/` subdirectories for better organization
- Error log still named `wayback_errors.log`

## Testing Strategy

### Test Cases

1. **All tools enabled, no flags**: Verify all three tools run, output in ./results/
2. **--disable gau**: Verify only waybackurls and waymore run
3. **--disable waybackurls,gau**: Verify only waymore runs
4. **--disable waybackurls,gau,waymore**: Verify error and exit
5. **--jsanalysis without xnLinkFinder**: Verify error and exit
6. **--jsanalysis with xnLinkFinder**: Verify JS extraction and analysis per subdomain
7. **--verbose**: Verify per-tool statistics displayed
8. **--output-dir /custom/path**: Verify output in custom directory
9. **Single tool failure**: Verify other tools continue, error logged
10. **Multiple domains in parallel**: Verify max 2 domains processed concurrently

### Edge Cases

- Empty input (no domains)
- Domain with no results from any tool
- Domain with no JS files
- Single subdomain vs multiple subdomains in JS analysis
- Tool missing from PATH
- Permission issues with output directory

## Success Criteria

1. ✅ All three URL collection tools (waybackurls, gau, waymore) integrated and run in parallel
2. ✅ Organized output structure with domain subdirectories
3. ✅ JS file extraction using pattern `\.js(\?|$)`
4. ✅ Optional JS analysis with xnLinkFinder, grouped by subdomain
5. ✅ Flexible tool selection via --disable flag
6. ✅ Verbose mode showing per-tool statistics
7. ✅ Graceful error handling with comprehensive logging
8. ✅ Maintains parallel execution performance
9. ✅ Works across different systems (tools found via PATH)
10. ✅ Clear usage documentation and examples

## Future Enhancements

Potential future improvements (out of scope for this design):

- Support for additional archive sources
- Rate limiting configuration per tool
- Resume capability for interrupted scans
- JSON output format option
- Integration with other analysis tools beyond xnLinkFinder
- Custom regex patterns for file extraction (beyond just .js)
