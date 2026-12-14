#!/bin/bash
# Exercise installation without Xcode, Keychain access, or launching an app.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/project/scripts" "$tmp/home/Applications/Translator.app/Contents/MacOS"
cp "$root/scripts/install.sh" "$root/scripts/local-signing.cnf" "$tmp/project/scripts/"

cat > "$tmp/mock" <<'MOCK'
#!/bin/bash
set -euo pipefail
case "$(basename "$0")" in
    xcodegen|xcrun) exit 0 ;;
    open)
        echo "open $*" >> "$HOME/.translator-test-open-log"
        exit 0
        ;;
    codesign)
        if [[ "${1:-}" == "-d" && "${2:-}" == "-r-" ]]; then
            target_bundle="${3:-}"
            if [[ -f "$target_bundle/Contents/MacOS/signing-requirement" ]]; then
                cat "$target_bundle/Contents/MacOS/signing-requirement"
            else
                echo '# designated => cdhash H"0000000000000000000000000000000000000000"'
            fi
        fi
        exit 0
        ;;
    tccutil)
        echo "tccutil $*" >> "$HOME/.translator-test-tccutil-log"
        exit 0
        ;;
    openssl)
        for argument in "$@"; do
            if [[ "$argument" == *.pem || "$argument" == *.p12 ]]; then
                touch "$argument"
            fi
        done
        echo "openssl $*" >> "$HOME/.translator-test-openssl-log"
        exit 0
        ;;
    security)
        record_keychain_flag() {
            local output_file="$1"
            shift
            local expect_keychain=0
            local argument
            for argument in "$@"; do
                if [[ "$expect_keychain" == 1 ]]; then
                    printf '%s' "$argument" > "$output_file"
                    return
                fi
                if [[ "$argument" == "-k" ]]; then
                    expect_keychain=1
                fi
            done
        }
        subcommand="${1:-}"
        case "$subcommand" in
            find-identity)
                if [[ -f "$HOME/.translator-test-cert-trusted" ]]; then
                    echo '  1) ABCDEF1234567890 "Translator Local Development"'
                    echo '     1 valid identities found'
                else
                    echo '     0 valid identities found'
                fi
                ;;
            default-keychain)
                keychain_path="${INSTALL_TEST_KEYCHAIN_PATH:-$HOME/Library/Keychains/login.keychain-db}"
                printf '    "%s"\n' "$keychain_path"
                ;;
            import)
                shift
                record_keychain_flag "$HOME/.translator-test-import-keychain" "$@"
                touch "$HOME/.translator-test-cert-imported"
                ;;
            add-trusted-cert)
                shift
                record_keychain_flag "$HOME/.translator-test-trust-keychain" "$@"
                if [[ "${INSTALL_TEST_FAIL_TRUST:-0}" == 1 ]]; then
                    exit 1
                fi
                touch "$HOME/.translator-test-cert-trusted"
                ;;
            delete-certificate)
                shift
                last_argument=""
                for argument in "$@"; do
                    last_argument="$argument"
                done
                printf '%s' "$last_argument" > "$HOME/.translator-test-delete-keychain"
                touch "$HOME/.translator-test-cert-deleted"
                rm -f "$HOME/.translator-test-cert-imported" "$HOME/.translator-test-cert-trusted"
                ;;
        esac
        exit 0
        ;;
    pgrep)
        [[ -e "$HOME/.translator-test-running" ]]
        ;;
    pkill)
        echo "pkill $*" >> "$HOME/.translator-test-pkill-log"
        rm -f "$HOME/.translator-test-running"
        exit 0
        ;;
    xcodebuild)
        [[ "${1:-}" != -version ]] || exit 0
        signing_identity_used="-"
        for argument in "$@"; do
            if [[ "$argument" == CODE_SIGN_IDENTITY=* ]]; then
                signing_identity_used="${argument#CODE_SIGN_IDENTITY=}"
                printf '%s' "$signing_identity_used" > "$HOME/.translator-test-signing-identity"
            fi
        done
        [[ "${INSTALL_TEST_FAIL_BUILD:-0}" != 1 ]] || exit 1
        mkdir -p build/Build/Products/Release/Translator.app/Contents/MacOS
        printf 'new binary' > build/Build/Products/Release/Translator.app/Contents/MacOS/Translator
        if [[ "$signing_identity_used" == "-" ]]; then
            printf '# designated => cdhash H"%s"\n' "${INSTALL_TEST_ADHOC_HASH:-1111111111111111111111111111111111111111}" \
                > build/Build/Products/Release/Translator.app/Contents/MacOS/signing-requirement
        else
            printf 'designated => identifier "co.yuritoledo.translator" and certificate leaf[subject.CN] = "%s"\n' "$signing_identity_used" \
                > build/Build/Products/Release/Translator.app/Contents/MacOS/signing-requirement
        fi
        if [[ "${INSTALL_TEST_START_DURING_BUILD:-0}" == 1 ]]; then
            touch "$HOME/.translator-test-running"
        fi
        ;;
    mv)
        if [[ "${INSTALL_TEST_FAIL_MOVE:-0}" == 1 && "$1" == */.translator-install*/Translator.app ]]; then
            exit 1
        fi
        exec /bin/mv "$@"
        ;;
esac
MOCK
chmod +x "$tmp/mock"
for command in xcodegen xcrun xcodebuild codesign open pgrep pkill mv openssl security tccutil; do
    ln -s "$tmp/mock" "$tmp/bin/$command"
done
export HOME="$tmp/home" PATH="$tmp/bin:$PATH"
app="$HOME/Applications/Translator.app"

assert_file_exists() {
    local expected_path="$1"
    local failure_message="$2"
    if [[ ! -f "$expected_path" ]]; then
        echo "FAIL: $failure_message" >&2
        exit 1
    fi
}

assert_recorded_value() {
    local record_path="$1"
    local expected_value="$2"
    local failure_label="$3"
    assert_file_exists "$record_path" "$failure_label record file is missing"
    local actual_value
    actual_value="$(cat "$record_path")"
    if [[ "$actual_value" != "$expected_value" ]]; then
        echo "FAIL: expected $failure_label '$expected_value', got: '$actual_value'" >&2
        exit 1
    fi
}

assert_signing_identity() {
    assert_recorded_value "$HOME/.translator-test-signing-identity" "$1" "signing identity"
}

assert_tcc_reset() {
    if ! grep -Fxq "tccutil reset Accessibility co.yuritoledo.translator" "$HOME/.translator-test-tccutil-log" 2>/dev/null; then
        echo "FAIL: $1" >&2
        exit 1
    fi
}

printf 'old debug library' > "$app/Contents/MacOS/Translator.debug.dylib"
printf '# designated => cdhash H"0000000000000000000000000000000000000000"\n' > "$app/Contents/MacOS/signing-requirement"

bash "$tmp/project/scripts/install.sh" >/dev/null
assert_file_exists "$app/Contents/MacOS/Translator" 'installed app bundle must contain the Translator binary'
if [[ -e "$app/Contents/MacOS/Translator.debug.dylib" ]]; then
    echo 'FAIL: updating retains a stale Debug library' >&2
    exit 1
fi
echo 'PASS: update replaces the whole app bundle'

assert_signing_identity "Translator Local Development"
assert_file_exists "$HOME/.translator-test-cert-trusted" 'first install must trust the generated local signing certificate'
echo 'PASS: first install creates and trusts local signing certificate'

assert_tcc_reset 'changing designated requirement from ad-hoc to certificate must reset stale Accessibility entry'
echo 'PASS: migrating from ad-hoc to certificate resets stale Accessibility entry'

rm -f "$HOME/.translator-test-openssl-log" "$HOME/.translator-test-tccutil-log"
bash "$tmp/project/scripts/install.sh" >/dev/null
if [[ -e "$HOME/.translator-test-openssl-log" ]]; then
    echo 'FAIL: subsequent install must reuse existing certificate without calling openssl' >&2
    exit 1
fi
if [[ -e "$HOME/.translator-test-tccutil-log" ]]; then
    echo 'FAIL: matching certificate designated requirement must not reset Accessibility permissions' >&2
    exit 1
fi
echo 'PASS: subsequent install reuses certificate and keeps Accessibility permissions'

rm -f "$HOME/.translator-test-cert-trusted" "$HOME/.translator-test-cert-imported" "$HOME/.translator-test-cert-deleted"
INSTALL_TEST_FAIL_TRUST=1 INSTALL_TEST_ADHOC_HASH=1111111111111111111111111111111111111111 bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1
assert_signing_identity "-"
if [[ ! -f "$HOME/.translator-test-cert-deleted" || -f "$HOME/.translator-test-cert-imported" ]]; then
    echo 'FAIL: trust failure must clean up untrusted certificate from Keychain' >&2
    exit 1
fi
echo 'PASS: canceled trust prompt cleans up untrusted certificate and falls back to ad-hoc signing'

rm -f "$HOME/.translator-test-tccutil-log"
INSTALL_TEST_FAIL_TRUST=1 INSTALL_TEST_ADHOC_HASH=2222222222222222222222222222222222222222 bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1
assert_tcc_reset 'updating between ad-hoc builds with different cdhash must reset stale Accessibility entry'
echo 'PASS: ad-hoc rebuild with changed cdhash resets stale Accessibility entry'

TRANSLATOR_SIGNING_IDENTITY="Custom Developer Identity" bash "$tmp/project/scripts/install.sh" >/dev/null
assert_signing_identity "Custom Developer Identity"
echo 'PASS: explicit TRANSLATOR_SIGNING_IDENTITY override is honored'

spaced_keychain_path="/Volumes/Developer Data/Keychains/login.keychain-db"
rm -f "$HOME/.translator-test-cert-trusted" "$HOME/.translator-test-cert-imported" \
    "$HOME/.translator-test-cert-deleted" "$HOME/.translator-test-import-keychain" \
    "$HOME/.translator-test-trust-keychain" "$HOME/.translator-test-delete-keychain"
INSTALL_TEST_KEYCHAIN_PATH="$spaced_keychain_path" INSTALL_TEST_FAIL_TRUST=1 \
    bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1
assert_signing_identity "-"
assert_recorded_value "$HOME/.translator-test-import-keychain" "$spaced_keychain_path" "security import keychain path"
assert_recorded_value "$HOME/.translator-test-trust-keychain" "$spaced_keychain_path" "security add-trusted-cert keychain path"
assert_recorded_value "$HOME/.translator-test-delete-keychain" "$spaced_keychain_path" "security delete-certificate keychain path"
echo 'PASS: Keychain paths with spaces are preserved when cleaning up an untrusted certificate'

rm -f "$HOME/.translator-test-cert-trusted" "$HOME/.translator-test-cert-imported" \
    "$HOME/.translator-test-import-keychain" "$HOME/.translator-test-trust-keychain"
INSTALL_TEST_KEYCHAIN_PATH="$spaced_keychain_path" bash "$tmp/project/scripts/install.sh" >/dev/null
assert_signing_identity "Translator Local Development"
assert_recorded_value "$HOME/.translator-test-import-keychain" "$spaced_keychain_path" "security import keychain path"
assert_recorded_value "$HOME/.translator-test-trust-keychain" "$spaced_keychain_path" "security add-trusted-cert keychain path"
echo 'PASS: Keychain paths with spaces are preserved for certificate import and trust'

printf 'existing install' > "$app/keep-me"
if INSTALL_TEST_FAIL_BUILD=1 bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1; then
    echo 'FAIL: build failure must stop installation' >&2
    exit 1
fi
assert_file_exists "$app/keep-me" 'build failure must keep the existing app intact'
echo 'PASS: build failure keeps the existing app'

if INSTALL_TEST_FAIL_MOVE=1 bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1; then
    echo 'FAIL: install failure must return an error' >&2
    exit 1
fi
assert_file_exists "$app/keep-me" 'failed installation must restore the existing app'
echo 'PASS: failed installation restores the existing app'

rm -f "$HOME/.translator-test-pkill-log" "$HOME/.translator-test-open-log"
touch "$HOME/.translator-test-running"
bash "$tmp/project/scripts/install.sh" >/dev/null
if [[ -e "$HOME/.translator-test-running" ]] \
    || ! grep -Fxq "pkill -x Translator" "$HOME/.translator-test-pkill-log" 2>/dev/null \
    || ! grep -Fxq "open $app" "$HOME/.translator-test-open-log" 2>/dev/null; then
    echo 'FAIL: running app must be stopped before installation and reopened afterward' >&2
    exit 1
fi
echo 'PASS: running app is stopped, updated, and reopened'

rm -f "$HOME/.translator-test-pkill-log" "$HOME/.translator-test-open-log"
INSTALL_TEST_START_DURING_BUILD=1 bash "$tmp/project/scripts/install.sh" >/dev/null
if [[ -e "$HOME/.translator-test-running" ]] \
    || ! grep -Fxq "pkill -x Translator" "$HOME/.translator-test-pkill-log" 2>/dev/null \
    || ! grep -Fxq "open $app" "$HOME/.translator-test-open-log" 2>/dev/null; then
    echo 'FAIL: app started during build must be stopped before replacing bundle and reopened afterward' >&2
    exit 1
fi
echo 'PASS: app started during build is stopped, updated, and reopened'

printf 'existing install' > "$app/keep-me"
mkdir "$HOME/Applications/.translator-install"
printf 'another installer' > "$HOME/Applications/.translator-install/keep-lock"
if bash "$tmp/project/scripts/install.sh" >/dev/null 2>&1; then
    echo 'FAIL: overlapping installation must be blocked' >&2
    exit 1
fi
assert_file_exists "$app/keep-me" 'existing install lock must keep the existing app untouched'
assert_file_exists "$HOME/Applications/.translator-install/keep-lock" 'existing install lock directory must remain untouched'
echo 'PASS: an existing install lock is respected'
