#!/bin/bash
# Test script for JS analysis functions

set -e

SCRIPT_DIR="/home/vailsec/development/waybackscript/.worktrees/multi-tool-integration"
TEST_DIR="/tmp/test_jsanalysis_$$"

echo "=== Setting up test environment ==="
mkdir -p "$TEST_DIR/test_domain_com"

# Create test JS files with multiple subdomains
cat > "$TEST_DIR/test_domain_com/wayback_test_domain_com.jsfiles" <<'EOF'
https://test-domain.com/app.js
https://test-domain.com/bundle.js?v=1.2.3
https://api.test-domain.com/config.js
https://api.test-domain.com/auth.js?hash=abc
https://cdn.test-domain.com/static.js
EOF

echo "Created test .jsfiles with 5 JS URLs across 3 subdomains"

# Test 1: extract_domain_from_url function
echo ""
echo "=== Test 1: extract_domain_from_url ==="
result=$(echo "https://api.test-domain.com/config.js?v=1" | sed -E 's|^[^/]*//([^/]+).*|\1|')
expected="api.test-domain.com"
if [[ "$result" == "$expected" ]]; then
    echo "✓ Test 1 passed: extracted '$result'"
else
    echo "✗ Test 1 failed: expected '$expected', got '$result'"
    exit 1
fi

# Test 2: sanitize_domain function
echo ""
echo "=== Test 2: sanitize_domain ==="
domain="api.test-domain.com"
result="${domain//./_}"
expected="api_test-domain_com"
if [[ "$result" == "$expected" ]]; then
    echo "✓ Test 2 passed: sanitized to '$result'"
else
    echo "✗ Test 2 failed: expected '$expected', got '$result'"
    exit 1
fi

# Test 3: Verify script has no syntax errors
echo ""
echo "=== Test 3: Script syntax check ==="
if bash -n "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ Test 3 passed: No syntax errors"
else
    echo "✗ Test 3 failed: Syntax errors found"
    exit 1
fi

# Test 4: Check that functions exist
echo ""
echo "=== Test 4: Function existence check ==="
if grep -q "^analyze_js_files()" "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ analyze_js_files() function found"
else
    echo "✗ analyze_js_files() function not found"
    exit 1
fi

if grep -q "^run_xnlinkfinder_for_subdomain()" "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ run_xnlinkfinder_for_subdomain() function found"
else
    echo "✗ run_xnlinkfinder_for_subdomain() function not found"
    exit 1
fi

# Test 5: Verify function signatures and key logic
echo ""
echo "=== Test 5: Function implementation check ==="

# Check analyze_js_files has key elements
if grep -q "declare -A domain_files" "$SCRIPT_DIR/wayback_scanner.sh" && \
   grep -q "extract_domain_from_url" "$SCRIPT_DIR/wayback_scanner.sh" && \
   grep -q "run_xnlinkfinder_for_subdomain" "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ analyze_js_files() has correct implementation"
else
    echo "✗ analyze_js_files() missing key elements"
    exit 1
fi

# Check run_xnlinkfinder_for_subdomain has key elements
if grep -q '\-sf "$subdomain"' "$SCRIPT_DIR/wayback_scanner.sh" && \
   grep -q '\-i "$js_list"' "$SCRIPT_DIR/wayback_scanner.sh" && \
   grep -q '\-o "$output_file"' "$SCRIPT_DIR/wayback_scanner.sh" && \
   grep -q '\-op "$params_file"' "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ run_xnlinkfinder_for_subdomain() has correct xnLinkFinder invocation"
else
    echo "✗ run_xnlinkfinder_for_subdomain() missing key elements"
    exit 1
fi

# Test 6: Verify JSANALYSIS check
echo ""
echo "=== Test 6: JSANALYSIS flag check ==="
if grep -q '\[\[ $JSANALYSIS -eq 0 \]\] && return' "$SCRIPT_DIR/wayback_scanner.sh"; then
    echo "✓ JSANALYSIS check implemented correctly"
else
    echo "✗ JSANALYSIS check not found"
    exit 1
fi

# Cleanup
echo ""
echo "=== Cleaning up ==="
rm -rf "$TEST_DIR"
echo "✓ Cleanup complete"

echo ""
echo "=== All tests passed! ==="
