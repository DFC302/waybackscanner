#!/bin/bash

# Wayback Scanner - Process domains with waybackurls and gau in parallel
# Usage: cat domains.txt | ./wayback_scanner.sh
#
# This script processes multiple domains concurrently using two tools:
# - waybackurls: Fetches wayback machine URLs for a domain
# - gau: Fetches URLs from multiple internet archive sources
#
# Features:
# - Parallel processing with controlled concurrency (max 2 domains at once)
# - Each domain runs both tools in parallel
# - Error logging with timestamps
# - Graceful error handling (continues on tool failures)
# - Temp file cleanup after each tool execution

set -o pipefail

# Configuration
readonly MAX_CONCURRENT_DOMAINS=2

# New configuration variables
OUTPUT_DIR="./results"
ERROR_LOG="wayback_errors.log"
VERBOSE=0
JSANALYSIS=0
DISABLE_TOOLS=""
ENABLED_TOOLS=("waybackurls" "gau" "waymore")

# Parse command line arguments
# Purpose: Process optional flags for output directory, verbose mode, tool disabling, and JS analysis
# Parameters: $@ - all command line arguments
# Returns: Sets global variables OUTPUT_DIR, VERBOSE, JSANALYSIS, DISABLE_TOOLS
# Side effects: Exits with usage message if invalid arguments provided
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --output-dir)
                OUTPUT_DIR="$2"
                shift 2
                ;;
            --verbose)
                VERBOSE=1
                shift
                ;;
            --jsanalysis)
                JSANALYSIS=1
                shift
                ;;
            --disable)
                DISABLE_TOOLS="$2"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo "ERROR: Unknown option: $1" >&2
                usage
                exit 1
                ;;
        esac
    done
}

# Find tool binary in PATH
# Purpose: Locate executable for a given tool name
# Parameters:
#   $1: tool_name - name of the tool to find (e.g., "waybackurls")
# Returns: Outputs full path to tool if found, empty string otherwise
# Side effects: None
find_tool() {
    local tool_name="$1"
    command -v "$tool_name" 2>/dev/null || echo ""
}

# Discover tool binaries in PATH
WAYBACKURLS_BIN=$(find_tool "waybackurls")
GAU_BIN=$(find_tool "gau")
WAYMORE_BIN=$(find_tool "waymore")
XNLINKFINDER_BIN=$(find_tool "xnLinkFinder")

# Usage message
usage() {
    cat <<EOF
Usage: cat domains.txt | $0 [OPTIONS]
   or: $0 [OPTIONS] < domains.txt

Multi-tool wayback scanner with organized output and optional JS analysis.

Options:
  --output-dir <path>     Store results in directory (default: ./results)
                         Creates subdirectory per domain with organized output

  --verbose              Show detailed progress and per-tool statistics
                         Displays URL counts as each tool completes

  --disable <tools>      Comma-separated list of tools to disable
                         Options: waybackurls, gau, waymore
                         At least one tool must remain enabled

  --jsanalysis          Analyze JS files with xnLinkFinder
                         Extracts .js files and discovers endpoints/parameters
                         Groups analysis by subdomain with scoped results

  -h, --help            Show this help message

Examples:
  # Basic usage with all tools, output to ./results
  cat domains.txt | $0

  # Verbose output with custom directory
  cat domains.txt | $0 --verbose --output-dir ~/recon/targets

  # Disable waymore, enable JS analysis
  cat domains.txt | $0 --disable waymore --jsanalysis

  # Only use waybackurls with JS analysis
  cat domains.txt | $0 --disable gau,waymore --jsanalysis --verbose

Output Structure:
  \$OUTPUT_DIR/
    ├── example_com/
    │   ├── wayback_example_com.all          # All unique URLs
    │   ├── wayback_example_com.jsfiles      # Extracted JS URLs
    │   ├── xnl_api_example_com_output.txt   # [if --jsanalysis]
    │   └── xnl_api_example_com_parameters.txt
    └── wayback_errors.log                    # Error log

Configuration:
  - Max concurrent domains: $MAX_CONCURRENT_DOMAINS
  - Tools: waybackurls, gau, waymore (discoverable in PATH)
  - JS analysis: xnLinkFinder (if --jsanalysis enabled)
EOF
}

# Validate required tools are installed based on enabled flags
# Purpose: Check that tools are available and handle --disable flag
# Parameters: None (uses global DISABLE_TOOLS, JSANALYSIS)
# Returns: Exits with code 1 if validation fails
# Side effects:
#   - Modifies ENABLED_TOOLS array based on --disable flag
#   - Prints validation status to stdout/stderr
validate_tools() {
    local -a disabled_array
    local -a final_enabled=()
    local tool
    local missing_tools=()
    local available_count=0

    # Parse --disable flag (comma-separated list)
    if [[ -n "$DISABLE_TOOLS" ]]; then
        IFS=',' read -ra disabled_array <<< "$DISABLE_TOOLS"

        # Validate disabled tool names
        for tool in "${disabled_array[@]}"; do
            if [[ ! " ${ENABLED_TOOLS[@]} " =~ " ${tool} " ]]; then
                echo "ERROR: Invalid tool name in --disable: $tool" >&2
                echo "Valid options: waybackurls, gau, waymore" >&2
                exit 1
            fi
        done

        # Remove disabled tools from enabled list
        for tool in "${ENABLED_TOOLS[@]}"; do
            if [[ ! " ${disabled_array[@]} " =~ " ${tool} " ]]; then
                final_enabled+=("$tool")
            fi
        done
        ENABLED_TOOLS=("${final_enabled[@]}")
    fi

    # Check if at least one tool is enabled
    if [[ ${#ENABLED_TOOLS[@]} -eq 0 ]]; then
        echo "ERROR: At least one URL collection tool must be enabled" >&2
        echo "Cannot disable all tools (waybackurls, gau, waymore)" >&2
        exit 1
    fi

    # Validate each enabled tool exists
    for tool in "${ENABLED_TOOLS[@]}"; do
        case "$tool" in
            waybackurls)
                if [[ -n "$WAYBACKURLS_BIN" ]]; then
                    ((available_count++))
                else
                    missing_tools+=("waybackurls")
                fi
                ;;
            gau)
                if [[ -n "$GAU_BIN" ]]; then
                    ((available_count++))
                else
                    missing_tools+=("gau")
                fi
                ;;
            waymore)
                if [[ -n "$WAYMORE_BIN" ]]; then
                    ((available_count++))
                else
                    missing_tools+=("waymore")
                fi
                ;;
        esac
    done

    # Error if no enabled tools are available
    if [[ $available_count -eq 0 ]]; then
        echo "ERROR: No URL collection tools found" >&2
        echo "Enabled tools: ${ENABLED_TOOLS[*]}" >&2
        echo "Please install at least one of: ${ENABLED_TOOLS[*]}" >&2
        exit 1
    fi

    # Validate xnLinkFinder if --jsanalysis is enabled
    if [[ $JSANALYSIS -eq 1 ]]; then
        if [[ -z "$XNLINKFINDER_BIN" ]]; then
            echo "ERROR: xnLinkFinder required for --jsanalysis but not found in PATH" >&2
            exit 1
        fi
    fi

    # Warn about missing tools but continue
    if [[ ${#missing_tools[@]} -gt 0 ]]; then
        echo "WARNING: Some tools not found: ${missing_tools[*]}" >&2
    fi

    # Display which tools will be used
    local -a available_tools=()
    for tool in "${ENABLED_TOOLS[@]}"; do
        case "$tool" in
            waybackurls) [[ -n "$WAYBACKURLS_BIN" ]] && available_tools+=("waybackurls") ;;
            gau) [[ -n "$GAU_BIN" ]] && available_tools+=("gau") ;;
            waymore) [[ -n "$WAYMORE_BIN" ]] && available_tools+=("waymore") ;;
        esac
    done

    echo "Tools validated: ${available_tools[*]}"
    [[ $JSANALYSIS -eq 1 ]] && echo "JS analysis enabled: xnLinkFinder"
}

# Log error with timestamp to error log file
# Purpose: Record tool execution failures with domain, tool name, and error details
# Parameters:
#   $1: domain - the domain being processed
#   $2: tool - the tool name (waybackurls or gau)
#   $3: error_msg - the error message/details
# Returns: None (logs to file)
# Side effects: Appends entry to ERROR_LOG file, creates file if it doesn't exist
log_error() {
    local domain="$1"
    local tool="$2"
    local error_msg="$3"
    local timestamp

    # Generate current timestamp in standard format
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    # Append formatted error log entry
    echo "$timestamp - $domain - $tool - Error: $error_msg" >> "$ERROR_LOG"
}

# Sanitize domain name for use as filename
# Purpose: Convert domain names to valid filenames by replacing dots with underscores
# Parameters:
#   $1: domain - the domain name to sanitize (e.g., "example.com")
# Returns: Outputs sanitized domain name to stdout (e.g., "example_com")
# Side effects: None
# Example: sanitize_domain "sub.example.com" outputs "sub_example_com"
sanitize_domain() {
    local domain="$1"
    # Replace all dots (.) with underscores (_) for filename compatibility
    echo "${domain//./_}"
}

# Extract domain/host from a URL
# Purpose: Parse the host portion from a full URL
# Parameters:
#   $1: url - full URL (e.g., "https://api.example.com/file.js?v=1")
# Returns: Outputs domain/host (e.g., "api.example.com")
# Side effects: None
# Example: extract_domain_from_url "https://api.example.com/path" outputs "api.example.com"
extract_domain_from_url() {
    local url="$1"
    # Extract host portion: https://api.example.com/path -> api.example.com
    echo "$url" | sed -E 's|^[^/]*//([^/]+).*|\1|'
}

# Create output directory structure for a domain
# Purpose: Set up organized directory for domain-specific results
# Parameters:
#   $1: domain - the domain being processed
# Returns: Outputs the created directory path
# Side effects: Creates directory structure under OUTPUT_DIR
create_domain_directory() {
    local domain="$1"
    local sanitized
    local domain_dir

    sanitized=$(sanitize_domain "$domain")
    domain_dir="${OUTPUT_DIR}/${sanitized}"

    mkdir -p "$domain_dir"
    echo "$domain_dir"
}

# Run waybackurls for a domain
# Purpose: Execute waybackurls and save output to temporary file
# Parameters:
#   $1: domain - the domain to scan
#   $2: domain_dir - directory to save output
#   $3: sanitized_domain - sanitized domain name for file naming
# Returns: None
# Side effects: Creates temp file, logs errors on failure
run_waybackurls() {
    local domain="$1"
    local domain_dir="$2"
    local sanitized_domain="$3"
    local tmp_file="${domain_dir}/${sanitized_domain}_waybackurls.tmp"
    local stderr_file=$(mktemp)

    if echo "$domain" | "$WAYBACKURLS_BIN" > "$tmp_file" 2>"$stderr_file"; then
        local count=$(wc -l < "$tmp_file" 2>/dev/null || echo 0)
        [[ $VERBOSE -eq 1 ]] && echo "waybackurls completed for $domain: $count URLs found"
        rm -f "$stderr_file"
    else
        local exit_code=$?
        local error_msg=$(cat "$stderr_file")
        log_error "$domain" "waybackurls" "Exit code $exit_code, stderr: $error_msg"
        rm -f "$stderr_file"
        # Create empty tmp file to avoid merge errors
        touch "$tmp_file"
    fi
}

# Run gau for a domain
# Purpose: Execute gau with --subs flag and save output to temporary file
# Parameters:
#   $1: domain - the domain to scan
#   $2: domain_dir - directory to save output
#   $3: sanitized_domain - sanitized domain name for file naming
# Returns: None
# Side effects: Creates temp file, logs errors on failure
run_gau() {
    local domain="$1"
    local domain_dir="$2"
    local sanitized_domain="$3"
    local tmp_file="${domain_dir}/${sanitized_domain}_gau.tmp"
    local stderr_file=$(mktemp)

    if echo "$domain" | "$GAU_BIN" --subs > "$tmp_file" 2>"$stderr_file"; then
        local count=$(wc -l < "$tmp_file" 2>/dev/null || echo 0)
        [[ $VERBOSE -eq 1 ]] && echo "gau completed for $domain: $count URLs found"
        rm -f "$stderr_file"
    else
        local exit_code=$?
        local error_msg=$(cat "$stderr_file")
        log_error "$domain" "gau" "Exit code $exit_code, stderr: $error_msg"
        rm -f "$stderr_file"
        # Create empty tmp file to avoid merge errors
        touch "$tmp_file"
    fi
}

# Run waymore for a domain
# Purpose: Execute waymore in URL-only mode and save output to temporary file
# Parameters:
#   $1: domain - the domain to scan
#   $2: domain_dir - directory to save output
#   $3: sanitized_domain - sanitized domain name for file naming
# Returns: None
# Side effects: Creates temp file, logs errors on failure
run_waymore() {
    local domain="$1"
    local domain_dir="$2"
    local sanitized_domain="$3"
    local tmp_file="${domain_dir}/${sanitized_domain}_waymore.tmp"
    local waymore_output="${domain_dir}/${sanitized_domain}_waymore_out.txt"
    local stderr_file=$(mktemp)

    # Run waymore in URL-only mode with output file
    if "$WAYMORE_BIN" -i "$domain" -mode U -oU "$waymore_output" > /dev/null 2>"$stderr_file"; then
        # Copy waymore output to our temp file
        if [[ -f "$waymore_output" ]]; then
            cp "$waymore_output" "$tmp_file"
            rm -f "$waymore_output"
        else
            touch "$tmp_file"
        fi

        local count=$(wc -l < "$tmp_file" 2>/dev/null || echo 0)
        [[ $VERBOSE -eq 1 ]] && echo "waymore completed for $domain: $count URLs found"
        rm -f "$stderr_file"
    else
        local exit_code=$?
        local error_msg=$(cat "$stderr_file")
        log_error "$domain" "waymore" "Exit code $exit_code, stderr: $error_msg"
        rm -f "$stderr_file" "$waymore_output"
        # Create empty tmp file to avoid merge errors
        touch "$tmp_file"
    fi
}

# Merge and deduplicate results from all tools
# Purpose: Combine all tool outputs into a single deduplicated file
# Parameters:
#   $1: domain_dir - directory containing temp files
#   $2: sanitized_domain - sanitized domain name for file naming
#   $3: domain - original domain name for display
# Returns: None
# Side effects: Creates .all file, removes .tmp files
merge_and_deduplicate() {
    local domain_dir="$1"
    local sanitized_domain="$2"
    local domain="$3"
    local all_file="${domain_dir}/wayback_${sanitized_domain}.all"

    # Concatenate all tmp files, sort, and deduplicate
    cat "${domain_dir}/"*_*.tmp 2>/dev/null | sort -u > "$all_file"

    # Cleanup tmp files
    rm -f "${domain_dir}/"*_*.tmp

    local count=$(wc -l < "$all_file" 2>/dev/null || echo 0)
    [[ $VERBOSE -eq 1 ]] && echo "Merged and deduplicated: $count unique URLs"
}

# Extract JavaScript files from all URLs
# Purpose: Filter URLs to find only .js files (including those with query params)
# Parameters:
#   $1: domain_dir - directory containing .all file
#   $2: sanitized_domain - sanitized domain name for file naming
#   $3: domain - original domain name for display
# Returns: None
# Side effects: Creates .jsfiles file
extract_js_files() {
    local domain_dir="$1"
    local sanitized_domain="$2"
    local domain="$3"
    local all_file="${domain_dir}/wayback_${sanitized_domain}.all"
    local js_file="${domain_dir}/wayback_${sanitized_domain}.jsfiles"

    # Extract URLs ending in .js or .js? (with query params)
    # Pattern: \.js(\?|$) matches .js at end or .js followed by ?
    grep -E '\.js(\?|$)' "$all_file" > "$js_file" 2>/dev/null || touch "$js_file"

    local js_count=$(wc -l < "$js_file" 2>/dev/null || echo 0)
    [[ $VERBOSE -eq 1 ]] && echo "Extracted $js_count JS files for $domain"
}

# Analyze JavaScript files with xnLinkFinder
# Purpose: Group JS files by subdomain and run xnLinkFinder separately for each
# Parameters:
#   $1: domain_dir - directory containing .jsfiles
#   $2: sanitized_domain - sanitized domain name for file naming
#   $3: domain - original domain name for display
# Returns: None
# Side effects: Creates xnl_*_output.txt and xnl_*_parameters.txt files
analyze_js_files() {
    local domain_dir="$1"
    local sanitized_domain="$2"
    local domain="$3"
    local js_file="${domain_dir}/wayback_${sanitized_domain}.jsfiles"

    # Skip if --jsanalysis not enabled or no JS files found
    [[ $JSANALYSIS -eq 0 ]] && return
    [[ ! -s "$js_file" ]] && return

    # Group JS URLs by subdomain
    declare -A domain_files
    local url
    local subdomain
    local sanitized_sub

    while IFS= read -r url; do
        subdomain=$(extract_domain_from_url "$url")
        sanitized_sub=$(sanitize_domain "$subdomain")

        # Append URL to subdomain-specific temp file
        echo "$url" >> "${domain_dir}/js_${sanitized_sub}.tmp"
        domain_files["$sanitized_sub"]="$subdomain"
    done < "$js_file"

    # Run xnLinkFinder separately for each subdomain
    for sanitized_sub in "${!domain_files[@]}"; do
        run_xnlinkfinder_for_subdomain "$sanitized_sub" "${domain_files[$sanitized_sub]}" "$domain_dir"
    done
}

# Run xnLinkFinder for a specific subdomain's JS files
# Purpose: Execute xnLinkFinder with proper scope filter
# Parameters:
#   $1: sanitized_sub - sanitized subdomain name
#   $2: subdomain - original subdomain name
#   $3: domain_dir - directory containing JS files
# Returns: None
# Side effects: Creates output and parameters files, removes temp file
run_xnlinkfinder_for_subdomain() {
    local sanitized_sub="$1"
    local subdomain="$2"
    local domain_dir="$3"
    local js_list="${domain_dir}/js_${sanitized_sub}.tmp"
    local output_file="${domain_dir}/xnl_${sanitized_sub}_output.txt"
    local params_file="${domain_dir}/xnl_${sanitized_sub}_parameters.txt"
    local stderr_file=$(mktemp)

    # Run xnLinkFinder with scope filter
    if "$XNLINKFINDER_BIN" -i "$js_list" \
                          -sf "$subdomain" \
                          -o "$output_file" \
                          -op "$params_file" \
                          2>"$stderr_file"; then

        # Verbose output
        if [[ $VERBOSE -eq 1 ]]; then
            local endpoint_count=$(wc -l < "$output_file" 2>/dev/null || echo 0)
            local param_count=$(wc -l < "$params_file" 2>/dev/null || echo 0)
            echo "xnLinkFinder [$subdomain]: $endpoint_count endpoints, $param_count parameters"
        fi
        rm -f "$stderr_file"
    else
        local error_msg=$(cat "$stderr_file")
        log_error "$subdomain" "xnLinkFinder" "Exit code $?, stderr: $error_msg"
        rm -f "$stderr_file"
    fi

    # Cleanup temp file
    rm -f "$js_list"
}

# Process a single domain with all enabled tools in parallel
# Purpose: Run enabled URL collection tools concurrently, merge results, extract JS, analyze
# Parameters:
#   $1: domain - the domain to process (e.g., "example.com")
# Returns: None
# Side effects:
#   - Creates domain subdirectory under OUTPUT_DIR
#   - Creates .all file with merged results
#   - Creates .jsfiles with extracted JS URLs
#   - Creates xnl_* files if --jsanalysis enabled
#   - Logs errors via log_error if tools fail
process_domain() {
    local domain="$1"
    local sanitized
    local domain_dir
    local -a pids
    local pid

    # Create domain directory
    sanitized=$(sanitize_domain "$domain")
    domain_dir=$(create_domain_directory "$domain")

    echo "Processing: $domain"

    # Launch enabled tools in parallel
    pids=()

    # Check if tool is enabled and available, then run it
    if [[ " ${ENABLED_TOOLS[@]} " =~ " waybackurls " ]] && [[ -n "$WAYBACKURLS_BIN" ]]; then
        run_waybackurls "$domain" "$domain_dir" "$sanitized" &
        pids+=($!)
    fi

    if [[ " ${ENABLED_TOOLS[@]} " =~ " gau " ]] && [[ -n "$GAU_BIN" ]]; then
        run_gau "$domain" "$domain_dir" "$sanitized" &
        pids+=($!)
    fi

    if [[ " ${ENABLED_TOOLS[@]} " =~ " waymore " ]] && [[ -n "$WAYMORE_BIN" ]]; then
        run_waymore "$domain" "$domain_dir" "$sanitized" &
        pids+=($!)
    fi

    # Wait for all tools to complete
    for pid in "${pids[@]}"; do
        wait "$pid"
    done

    # Merge and deduplicate results
    merge_and_deduplicate "$domain_dir" "$sanitized" "$domain"

    # Extract JS files
    extract_js_files "$domain_dir" "$sanitized" "$domain"

    # Optional: JS analysis
    analyze_js_files "$domain_dir" "$sanitized" "$domain"

    # Final completion message
    local all_file="${domain_dir}/wayback_${sanitized}.all"
    local result_count=$(wc -l < "$all_file" 2>/dev/null || echo 0)
    echo "Completed: $domain ($result_count unique URLs found)"
}

# Process domains from stdin with controlled concurrency
# Purpose: Read domains from stdin and process them with max concurrent jobs
#   - Limits concurrent domain processing to MAX_CONCURRENT_DOMAINS
#   - Each domain runs process_domain in background
#   - Waits for all jobs to complete before returning
# Parameters: None (reads from stdin)
# Returns: None
# Side effects:
#   - Reads stdin and collects domains
#   - Launches background jobs (process_domain calls)
#   - Creates output files and logs errors
process_domains_parallel() {
    local -a domains    # Array to hold all domains read from stdin
    local -a pids       # Array to track process IDs of running jobs
    local domain        # Current domain being processed

    # Read all domains from stdin into array
    # - Use IFS= to preserve whitespace
    # - Skip empty lines
    while IFS= read -r domain; do
        # Skip empty lines
        [[ -z "$domain" ]] && continue
        domains+=("$domain")
    done

    echo "Loaded ${#domains[@]} domains to process"

    # Process domains with concurrency control
    for domain in "${domains[@]}"; do
        # Concurrency control: wait until a job finishes if at max capacity
        while (( ${#pids[@]} >= MAX_CONCURRENT_DOMAINS )); do
            # Check if any job has finished
            local finished=0
            for i in "${!pids[@]}"; do
                # Use kill -0 to check if process still exists (non-destructive)
                if ! kill -0 "${pids[$i]}" 2>/dev/null; then
                    # Process has finished, wait for it and remove from tracking
                    wait "${pids[$i]}"
                    unset "pids[$i]"
                    finished=1
                    break
                fi
            done

            # If no job finished yet, sleep briefly to avoid busy-waiting
            # Prevents CPU spinning while checking job status
            if (( ! finished )); then
                sleep 0.1
            fi
        done

        # Start processing domain in background
        # process_domain will run both waybackurls and gau concurrently
        process_domain "$domain" &
        pids+=($!)
    done

    # Wait for all remaining background jobs to complete
    # This ensures script doesn't exit until all processing is done
    for pid in "${pids[@]}"; do
        wait "$pid"
    done

    echo "All domains processed"
}

# Main execution entry point
# Purpose: Orchestrate the entire scanning process
#   1. Parse command line arguments
#   2. Validate required tools are available
#   3. Create output directory structure
#   4. Process domains from stdin with controlled parallelism
#   5. Report completion and error log location
# Parameters: $@ - command line arguments
# Returns: 0 on success, 1 if validation fails
main() {
    # Parse command line arguments
    parse_arguments "$@"

    # Validate required tools are installed and enabled
    validate_tools

    # Create output directory if it doesn't exist
    mkdir -p "$OUTPUT_DIR"

    # Move error log to output directory
    ERROR_LOG="${OUTPUT_DIR}/wayback_errors.log"

    # Read domains from stdin and process with controlled concurrency
    process_domains_parallel

    echo ""
    echo "Scan complete. Results saved to: $OUTPUT_DIR"
    echo "Check subdirectories for per-domain results:"
    echo "  - wayback_<domain>.all         All unique URLs"
    echo "  - wayback_<domain>.jsfiles     Extracted JS files"
    [[ $JSANALYSIS -eq 1 ]] && echo "  - xnl_<subdomain>_output.txt  Endpoints from xnLinkFinder"
    [[ $JSANALYSIS -eq 1 ]] && echo "  - xnl_<subdomain>_parameters.txt  Parameters from xnLinkFinder"
    echo ""

    # Inform user of error log if any errors occurred
    [[ -f "$ERROR_LOG" ]] && echo "Errors logged to: $ERROR_LOG"
}

# Execute main function with any provided command line arguments
main "$@"
