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
readonly ERROR_LOG="wayback_errors.log"
readonly WAYBACKURLS_BIN="$HOME/go/bin/waybackurls"
readonly GAU_BIN="$HOME/go/bin/gau"

# New configuration variables
OUTPUT_DIR="./results"
VERBOSE=0
JSANALYSIS=0
DISABLE_TOOLS=""
ENABLED_TOOLS=("waybackurls" "gau")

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

# Usage message
usage() {
    cat <<EOF
Usage: cat domains.txt | $0
   or: $0 < domains.txt

Process domains with waybackurls and gau in parallel.
Outputs saved to wayback_<domain>.txt files.
Errors logged to wayback_errors.log.

Configuration:
  - Max concurrent domains: $MAX_CONCURRENT_DOMAINS
  - waybackurls: $WAYBACKURLS_BIN
  - gau: $GAU_BIN
EOF
}

# Validate required tools are installed
# Purpose: Check that both waybackurls and gau binaries exist and are executable
# Parameters: None (uses global WAYBACKURLS_BIN and GAU_BIN)
# Returns: Exits with code 1 if any tool is missing, otherwise continues
# Side effects: Prints validation status to stdout/stderr
validate_tools() {
    local missing=0

    # Check waybackurls binary exists and is executable
    if [[ ! -x "$WAYBACKURLS_BIN" ]]; then
        echo "ERROR: waybackurls not found at $WAYBACKURLS_BIN" >&2
        missing=1
    fi

    # Check gau binary exists and is executable
    if [[ ! -x "$GAU_BIN" ]]; then
        echo "ERROR: gau not found at $GAU_BIN" >&2
        missing=1
    fi

    # Exit if any tools are missing
    if (( missing )); then
        echo "ERROR: Missing required tools. Please install them first." >&2
        exit 1
    fi

    echo "Tools validated: waybackurls and gau found"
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

# Process a single domain with both tools in parallel
# Purpose: Run waybackurls and gau tools concurrently for a given domain
#   - Both tools run simultaneously to maximize efficiency
#   - Each tool's output is appended to the same file
#   - Tool failures are logged but don't stop processing
# Parameters:
#   $1: domain - the domain to process (e.g., "example.com")
# Returns: None
# Side effects:
#   - Creates output file wayback_<sanitized_domain>.txt
#   - Appends tool output to output file
#   - Logs errors via log_error if tools fail
#   - Creates/deletes temporary files for stderr capture
process_domain() {
    local domain="$1"
    local sanitized
    local output_file
    local wayback_pid
    local gau_pid
    local wayback_status
    local gau_status

    # Convert domain to filename-safe format
    sanitized=$(sanitize_domain "$domain")
    output_file="wayback_${sanitized}.txt"

    echo "Processing: $domain -> $output_file"

    # Run waybackurls in background subprocess
    # - stdin: domain name piped to tool
    # - stdout: appended to output file
    # - stderr: captured in temp file for error logging
    {
        local stderr_file=$(mktemp)
        if echo "$domain" | "$WAYBACKURLS_BIN" >> "$output_file" 2>"$stderr_file"; then
            # Success: clean up temp stderr file
            rm -f "$stderr_file"
        else
            # Failure: log error with exit code and stderr content
            local error_msg=$(cat "$stderr_file")
            log_error "$domain" "waybackurls" "Exit code $?, stderr: $error_msg"
            rm -f "$stderr_file"
        fi
    } &
    wayback_pid=$!

    # Run gau in background subprocess
    # - stdin: domain name piped to tool
    # - options: --subs for subdomain enumeration
    # - stdout: appended to output file
    # - stderr: captured in temp file for error logging
    {
        local stderr_file=$(mktemp)
        if echo "$domain" | "$GAU_BIN" --subs >> "$output_file" 2>"$stderr_file"; then
            # Success: clean up temp stderr file
            rm -f "$stderr_file"
        else
            # Failure: log error with exit code and stderr content
            local error_msg=$(cat "$stderr_file")
            log_error "$domain" "gau" "Exit code $?, stderr: $error_msg"
            rm -f "$stderr_file"
        fi
    } &
    gau_pid=$!

    # Wait for both background jobs to complete and capture exit codes
    # This ensures both tools finish before moving to next domain
    wait "$wayback_pid"
    wayback_status=$?

    wait "$gau_pid"
    gau_status=$?

    # Sort and deduplicate the output file to remove duplicate URLs
    # This handles cases where both tools return the same URLs
    local result_count=0
    if [[ -f "$output_file" ]]; then
        sort -u "$output_file" -o "$output_file"
        result_count=$(wc -l < "$output_file")
    fi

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
#   1. Check for help flag
#   2. Validate required tools are available
#   3. Process domains from stdin with controlled parallelism
#   4. Report completion and error log location
# Parameters: $@ - command line arguments
# Returns: 0 on success, 1 if tools are missing
main() {
    parse_arguments "$@"

    # Show help message if user requested it
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        usage
        exit 0
    fi

    # Validate waybackurls and gau are installed and executable
    # This will exit with code 1 if any required tool is missing
    validate_tools

    # Read domains from stdin and process with controlled concurrency
    # - Max 2 domains processed simultaneously
    # - Each domain runs waybackurls and gau in parallel
    # - Errors are logged but processing continues
    process_domains_parallel

    echo "Scan complete. Check wayback_*.txt files for results."

    # Inform user of error log if any errors occurred
    [[ -f "$ERROR_LOG" ]] && echo "Errors logged to: $ERROR_LOG"
}

# Execute main function with any provided command line arguments
main "$@"
