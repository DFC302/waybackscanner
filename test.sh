#!/bin/bash
# Comprehensive test script for wayback_scanner.sh

set -e

SCRIPT="./wayback_scanner.sh"
TEST_DIR="/tmp/wayback_scanner_test_$$"
DOMAIN_FILE="$TEST_DIR/test_domains.txt"

# Setup
mkdir -p "$TEST_DIR"
echo "example.com" > "$DOMAIN_FILE"

echo "=== Test 1: Help Message ==="
$SCRIPT --help
echo "✓ Test 1 passed"
echo ""

echo "=== Test 2: Invalid Flag ==="
if $SCRIPT --invalid-flag 2>&1 | grep -q "Unknown option"; then
    echo "✓ Test 2 passed"
else
    echo "✗ Test 2 failed"
    exit 1
fi
echo ""

echo "=== Test 3: Disable All Tools ==="
if cat "$DOMAIN_FILE" | $SCRIPT --disable waybackurls,gau,waymore 2>&1 | grep -q "At least one"; then
    echo "✓ Test 3 passed"
else
    echo "✗ Test 3 failed"
    exit 1
fi
echo ""

echo "=== Test 4: Invalid Tool in Disable ==="
if cat "$DOMAIN_FILE" | $SCRIPT --disable invalid_tool 2>&1 | grep -q "Invalid tool name"; then
    echo "✓ Test 4 passed"
else
    echo "✗ Test 4 failed"
    exit 1
fi
echo ""

# Cleanup
rm -rf "$TEST_DIR"

echo ""
echo "All tests passed!"
