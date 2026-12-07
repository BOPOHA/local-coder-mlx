#!/usr/bin/env bash
set -uo pipefail

test_name="${1:?test name}"
work="${2:?work directory}"
cd "$work"

fail() {
    echo "FAIL: $*"
    exit 1
}

case "$test_name" in
    01-pomodoro)
        [ -s index.html ] || fail "index.html is missing or empty"
        grep -q '25:00' index.html || fail "25:00 is missing"
        grep -qi 'start' index.html || fail "Start button is missing"
        grep -qi 'pause' index.html || fail "Pause button is missing"
        grep -qi 'reset' index.html || fail "Reset button is missing"
        ! grep -Eq 'src=["'"'"']https?://|href=["'"'"']https?://' index.html || fail "external resource found"
        ;;
    02-notes)
        for f in index.html styles.css app.js; do
            [ -s "$f" ] || fail "$f is missing or empty"
        done
        node --check app.js >/dev/null 2>&1 || fail "app.js has a syntax error"
        grep -q 'localStorage' app.js || fail "localStorage is not used"
        grep -q 'textContent' app.js || fail "textContent is not used"
        ! grep -Eq 'src=["'"'"']https?://|href=["'"'"']https?://' index.html || fail "external resource found"
        ;;
    03-todo)
        for f in todo.py test_todo.py README.md; do
            [ -s "$f" ] || fail "$f is missing or empty"
        done
        python3 -m py_compile todo.py test_todo.py || fail "Python syntax error"
        TODO_FILE="${TMPDIR:-/tmp}/opencode-todo-$$.json" python3 -m unittest -v || fail "unit tests failed"
        ;;
    04-cloudfront-wp)
        for f in site.hcl terragrunt.hcl waf.tf README.md; do
            [ -s "$f" ] || fail "$f is missing or empty"
        done
        grep -q 'domain *= *"example.com"' site.hcl || fail "domain is not the sanitized input"
        grep -q 'policy_key_prefix *= *"example_com"' site.hcl || fail "policy_key_prefix is missing"
        grep -q 'origin_domain_name *= *"origin.example.com"' site.hcl || fail "origin_domain_name is missing"
        grep -q 'origin_protocol_policy *= *"https-only"' site.hcl || fail "HTTPS origin policy is missing"
        grep -q 'long_ttl_paths' site.hcl || fail "long_ttl_paths is missing"
        grep -q 'find_in_parent_folders("root.hcl")' terragrunt.hcl || fail "root include is missing"
        grep -q 'wordpress-siteground.hcl' terragrunt.hcl || fail "shared CloudFront template include is missing"
        grep -q 'expose *= *true' terragrunt.hcl || fail "envcommon expose is missing"
        grep -q 'aws_wafv2_web_acl' waf.tf || fail "WAF Web ACL is missing"
        grep -q 'scope *= *"CLOUDFRONT"' waf.tf || fail "WAF scope is not CLOUDFRONT"
        grep -q 'managed_rule_group_statement' waf.tf || fail "managed rule groups are missing"
        grep -q 'waf_managed_rule_groups' waf.tf || fail "managed rule group inputs are not used"
        grep -q 'rate_based_statement' waf.tf || fail "rate-based rule is missing"
        grep -q 'waf_rate_limit' waf.tf || fail "rate limit is missing"
        grep -q 'output *"web_acl_arn"' waf.tf || fail "WAF ARN output is missing"
        # Optional: put private identifiers (one extended regex) in tests/opencode/.leak-patterns (git-ignored).
        leak_file="$(dirname "$0")/.leak-patterns"
        if [ -s "$leak_file" ] && grep -Eiqf "$leak_file" site.hcl terragrunt.hcl waf.tf README.md; then
            fail "private identifiers leaked into the test output"
        fi
        mkdir -p /tmp/terraform-plugin-cache
        terraform fmt -recursive >/dev/null 2>&1
        TF_PLUGIN_CACHE_DIR=/tmp/terraform-plugin-cache terraform init -backend=false -input=false >/dev/null 2>&1 || fail "terraform init failed"
        TF_PLUGIN_CACHE_DIR=/tmp/terraform-plugin-cache terraform validate >/dev/null 2>&1 || fail "terraform validate failed"
        ;;
    *) fail "unknown test $test_name" ;;
esac

echo "PASS: $test_name"