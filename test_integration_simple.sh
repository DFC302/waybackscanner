#!/bin/bash
# Simple integration test for JS analysis

set -e

TEST_DIR="/tmp/test_integration_$$"

echo "=== Simple Integration Test: JS Analysis Workflow ==="
echo ""

# Setup
mkdir -p "$TEST_DIR/results/example_com"
cd "$TEST_DIR"

# Create mock xnLinkFinder
cat > xnLinkFinder <<'MOCKEOF'
#!/bin/bash
input_file=""
scope=""
output_file=""
params_file=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -i) input_file="$2"; shift 2 ;;
        -sf) scope="$2"; shift 2 ;;
        -o) output_file="$2"; shift 2 ;;
        -op) params_file="$2"; shift 2 ;;
        *) shift ;;
    esac
done

if [[ -z "$input_file" ]] || [[ -z "$output_file" ]] || [[ -z "$params_file" ]]; then
    exit 1
fi

# Create mock output
echo "https://$scope/api/endpoint1" > "$output_file"
echo "id" > "$params_file"
exit 0
MOCKEOF
chmod +x xnLinkFinder
export PATH="$TEST_DIR:$PATH"

# Verify mock works
echo "Testing mock xnLinkFinder..."
echo "https://example.com/test.js" > test_input.txt
if xnLinkFinder -i test_input.txt -sf example.com -o test_output.txt -op test_params.txt; then
    echo "✓ Mock xnLinkFinder works"
else
    echo "✗ Mock xnLinkFinder failed"
    exit 1
fi
echo ""

# Create test JS files
cat > results/example_com/wayback_example_com.jsfiles <<'EOF'
https://example.com/app.js
https://api.example.com/config.js
https://cdn.example.com/static.js
EOF

echo "Created test with 3 JS files from 3 subdomains"
echo ""

# Simulate the analyze_js_files workflow
echo "Step 1: Group JS files by subdomain..."
while IFS= read -r url; do
    subdomain=$(echo "$url" | sed -E 's|^[^/]*//([^/]+).*|\1|')
    sanitized=$(echo "$subdomain" | sed 's/\./_/g')
    echo "$url" >> "results/example_com/js_${sanitized}.tmp"
    echo "  Grouped $url -> js_${sanitized}.tmp"
done < results/example_com/wayback_example_com.jsfiles
echo ""

# Run xnLinkFinder for each group
echo "Step 2: Run xnLinkFinder for each subdomain..."
for js_file in results/example_com/js_*.tmp; do
    basename=$(basename "$js_file" .tmp)
    sanitized=${basename#js_}
    subdomain=$(head -1 "$js_file" | sed -E 's|^[^/]*//([^/]+).*|\1|')
    
    output="results/example_com/xnl_${sanitized}_output.txt"
    params="results/example_com/xnl_${sanitized}_parameters.txt"
    
    echo "  Running xnLinkFinder for $subdomain..."
    xnLinkFinder -i "$js_file" -sf "$subdomain" -o "$output" -op "$params"
    echo "    ✓ Created $output and $params"
    
    rm -f "$js_file"
done
echo ""

# Verify results
echo "Step 3: Verify output files..."
expected_outputs=(
    "xnl_example_com_output.txt"
    "xnl_example_com_parameters.txt"
    "xnl_api_example_com_output.txt"
    "xnl_api_example_com_parameters.txt"
    "xnl_cdn_example_com_output.txt"
    "xnl_cdn_example_com_parameters.txt"
)

all_found=true
for file in "${expected_outputs[@]}"; do
    full_path="results/example_com/$file"
    if [[ -f "$full_path" ]]; then
        echo "  ✓ Found: $file"
    else
        echo "  ✗ Missing: $file"
        all_found=false
    fi
done
echo ""

if $all_found; then
    echo "=== Integration test PASSED ==="
else
    echo "=== Integration test FAILED ==="
    exit 1
fi

# Cleanup
cd /
rm -rf "$TEST_DIR"
echo "Cleanup complete"
