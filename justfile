# project justfile

import? '.just/compliance.just'
import? '.just/gh-process.just'
import? '.just/pr-hook.just'
import? '.just/shellcheck.just'
import? '.just/cue-verify.just'
import? '.just/claude.just'
import? '.just/copilot.just'
import? '.just/repo-toml.just'
import? '.just/template-sync.just'
import? '.just/hooks.just'

# list recipes (default works without naming it)
[group('Utility')]
list:
    just --list
    @echo "{{GREEN}}Your justfile is waiting for more scripts and snippets{{NORMAL}}"

# build the ctm binary
[group('Utility')]
build:
    go build -o ctm .

# run go tests
[group('Testing/Automation')]
test:
    go test ./...

# run command tests
[group('Testing/Automation')]
local-test: build
	sudo ./ctm status 192.168.42.208
	sudo ./ctm status 192.168.42.204

[group('Testing/Automation')]
record-examples: build
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm status 192.168.42.204"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-status-1x.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm status 192.168.42.208"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-status-20.cast
	asciinema record --overwrite --command 'sh -c '\''c="./ctm -h"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-help.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm color_set 192.168.42.208 ff00ff"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-color_set-purple.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm up_hms 192.168.42.208"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-up_hms.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm up_run 192.168.42.208"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-up_run.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm up_pause 192.168.42.208"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-up_pause.cast
	asciinema record --overwrite --command 'sh -c '\''c="sudo ./ctm time 192.168.42.208"; printf "$ %s\n" "$c"; exec $c'\''' docs/ctm-time.cast

[group('Testing/Automation')]
convert-example-to-gif:
	agg --idle-time-limit 0.5 --rows 16 docs/ctm-status-1x.cast         docs/ctm-status-1x.gif
	agg --idle-time-limit 0.5 --rows 21 docs/ctm-status-20.cast         docs/ctm-status-20.gif
	agg --idle-time-limit 0.5 --rows 28 docs/ctm-help.cast              docs/ctm-help.gif
	agg --idle-time-limit 0.5 --rows 6  docs/ctm-color_set-purple.cast  docs/ctm-color_set-purple.gif
	agg --idle-time-limit 0.5 --rows 5  docs/ctm-up_hms.cast            docs/ctm-up_hms.gif
	agg --idle-time-limit 0.5 --rows 5  docs/ctm-up_run.cast            docs/ctm-up_run.gif
	agg --idle-time-limit 0.5 --rows 5  docs/ctm-up_pause.cast          docs/ctm-up_pause.gif
	agg --idle-time-limit 0.5 --rows 5  docs/ctm-time.cast              docs/ctm-time.gif


# release build platforms (goos-goarch pairs matching gh-observer release.yml)
release_platforms := "darwin-amd64 darwin-arm64 freebsd-386 freebsd-amd64 freebsd-arm64 linux-386 linux-amd64 linux-arm linux-arm64 windows-386 windows-amd64 windows-arm64"

# release version format (single-sourced so all release recipes validate alike)
release_version_regex := '^v[0-9]+(\.[0-9]+){0,2}$'

# validate a release tag early so a bad tag (e.g. v1.2.3-rc1) fails before
# build/attest/sign instead of at release-upload, which would leave dangling
# attestations for a tag that never gets release assets
[group('Release')]
release-validate $rel_version:
    #!/usr/bin/env bash
    set -euo pipefail

    # The '$rel_version' export puts the argument in the environment instead of
    # splicing it into this script as text.  Textual substitution of the argument
    # would let a crafted version like 'v1$(touch /tmp/pwned)' expand during
    # word expansion - double quotes in the justfile source are literal text to
    # bash once the payload's own quotes are spliced in, so they don't stop it.
    # shellcheck disable=SC2050  # {{release_version_regex}} is a just variable, expanded before shellcheck sees it
    # shellcheck disable=SC2154  # rel_version is exported by just via the '$' parameter prefix
    if [[ ! "$rel_version" =~ {{release_version_regex}} ]]; then
        echo "{{RED}}Error: Release version must be vN[.N[.N]] (e.g. v1, v0.2, v2.3.4){{NORMAL}}" >&2
        exit 1
    fi
    echo "{{GREEN}}Release version $rel_version is valid{{NORMAL}}"

# build cross-platform release binaries into dist/ as ctm-<goos>-<goarch>[.exe]
[group('Release')]
release-build:
    #!/usr/bin/env bash
    set -euo pipefail

    rm -rf dist/ctm-*
    # shellcheck disable=SC2043,SC1083  # {{release_platforms}} is a just variable, expanded before shellcheck sees it
    for platform in {{release_platforms}}; do
        goos="${platform%-*}"
        goarch="${platform#*-}"
        ext=""
        if [[ "$goos" == "windows" ]]; then
            ext=".exe"
        fi
        echo "{{BLUE}}Building ctm-${platform}${ext}...{{NORMAL}}"
        CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
            go build -trimpath -ldflags="-s -w" -o "dist/ctm-${platform}${ext}" .
    done
    ls -l dist/

    # darwin binaries can ship ad-hoc signed when cutting a release on
    # a Mac; codesign does not exist on the Linux CI runner, so only
    # Mac hosts get the pointer
    if [[ "$(uname -s)" == "Darwin" ]]; then
        echo "{{BLUE}}Tip: 'just release-macos-sign' ad-hoc signs the darwin binaries - run it before release-hashes/release-sign.{{NORMAL}}"
    fi

# ad-hoc codesign the darwin release binaries.  Go's linker ad-hoc
# signs darwin/arm64 even when cross-compiled from Linux, but darwin/
# amd64 cross-builds ship unsigned (amd64 tolerates that; arm64 does
# not) - the linker's gate is NeedCodeSign() = IsDarwin() &&
# IsARM64(), see
# https://github.com/golang/go/blob/master/src/cmd/link/internal/ld/lib.go
# codesign only exists on macOS, so the ubuntu-latest release
# workflow cannot run this recipe - it exists for cutting a release
# locally on a Mac.  Run it after release-build and before
# release-hashes/release-sign: signing rewrites the binaries, which
# would invalidate hashes and signatures taken beforehand.  The
# ad-hoc signature is the same one gh applies to downloaded
# darwin/arm64 extension binaries (codesignBinary in cli/cli:
# https://github.com/cli/cli/blob/trunk/pkg/cmd/extension/manager.go);
# gh's --preserve-metadata flags are dropped because Go binaries carry
# no entitlements or requirements to preserve.  Ad-hoc signing does
# NOT make macOS show the Local Network prompt (that is issue #34
# territory - the terminal-app toggle and real-signature workarounds
# live in the README's macOS note); it only gives darwin/amd64 the
# exec-level signature darwin/arm64 already ships with.
[group('Release')]
release-macos-sign:
    #!/usr/bin/env bash
    set -euo pipefail

    if [[ "$(uname -s)" != "Darwin" ]]; then
        echo "{{RED}}Error: release-macos-sign needs macOS (codesign) - the CI release runner is Linux{{NORMAL}}" >&2
        exit 1
    fi
    cd dist
    shopt -s nullglob extglob
    binaries=(ctm-darwin-!(*.sig|*.pem|*.bundle))
    if [[ "${#binaries[@]}" -eq 0 ]]; then
        echo "{{RED}}Error: no ctm-darwin-* binaries in dist/, run 'just release-build' first{{NORMAL}}" >&2
        exit 1
    fi
    for binary in "${binaries[@]}"; do
        echo "{{BLUE}}Ad-hoc signing ${binary}...{{NORMAL}}"
        codesign --force --sign - "$binary"
        codesign --verify --verbose=2 "$binary"
    done

# print base64 sha256 hashes of all release binaries (SLSA provenance subjects)
[group('Release')]
release-hashes:
    #!/usr/bin/env bash
    set -euo pipefail

    cd dist
    # extglob excludes sign artifacts so re-hashing after 'just release-sign'
    # doesn't inflate the SLSA subject list with .sig/.pem/.bundle files
    shopt -s nullglob extglob
    binaries=(ctm-!(*.sig|*.pem|*.bundle))
    if [[ "${#binaries[@]}" -eq 0 ]]; then
        echo "{{RED}}Error: no ctm-* binaries in dist/, run 'just release-build' first{{NORMAL}}" >&2
        exit 1
    fi
    sha256sum "${binaries[@]}" | base64 | tr -d '\n'

# sign release binaries with cosign (keyless, requires CI OIDC); run release-build first
[group('Release')]
release-sign:
    #!/usr/bin/env bash
    set -euo pipefail

    if ! command -v cosign >/dev/null 2>&1; then
        echo "{{RED}}Error: cosign not found on PATH{{NORMAL}}" >&2
        exit 1
    fi
    cd dist
    shopt -s nullglob extglob
    binaries=(ctm-!(*.sig|*.pem|*.bundle))
    if [[ "${#binaries[@]}" -eq 0 ]]; then
        echo "{{RED}}Error: no ctm-* binaries in dist/, run 'just release-build' first{{NORMAL}}" >&2
        exit 1
    fi
    for binary in "${binaries[@]}"; do
        cosign sign-blob --yes "$binary" \
            --output-signature "${binary}.sig" \
            --output-certificate "${binary}.pem" \
            --bundle "${binary}.bundle"
    done
    ls -l ctm-*.sig ctm-*.pem ctm-*.bundle

# upload binaries and signatures to an existing GitHub release via gh release upload
[group('Release')]
release-upload $rel_version:
    #!/usr/bin/env bash
    set -euo pipefail

    # '$rel_version' env export is injection-safe; see release-validate for why
    # shellcheck disable=SC2050  # {{release_version_regex}} is a just variable, expanded before shellcheck sees it
    # shellcheck disable=SC2154  # rel_version is exported by just via the '$' parameter prefix
    if [[ ! "$rel_version" =~ {{release_version_regex}} ]]; then
        echo "{{RED}}Error: Release version must be vN[.N[.N]] (e.g. v1, v0.2, v2.3.4){{NORMAL}}" >&2
        exit 1
    fi
    cd dist
    shopt -s nullglob
    assets=(ctm-*)
    if [[ "${#assets[@]}" -eq 0 ]]; then
        echo "{{RED}}Error: no ctm-* assets in dist/, run 'just release-build' first{{NORMAL}}" >&2
        exit 1
    fi
    gh release upload "$rel_version" --clobber -- "${assets[@]}"

# append binary verification instructions to an existing GitHub release's notes
[group('Release')]
release-notes $rel_version:
    #!/usr/bin/env bash
    set -euo pipefail

    # '$rel_version' env export is injection-safe; see release-validate for why
    # shellcheck disable=SC2050  # {{release_version_regex}} is a just variable, expanded before shellcheck sees it
    # shellcheck disable=SC2154  # rel_version is exported by just via the '$' parameter prefix
    if [[ ! "$rel_version" =~ {{release_version_regex}} ]]; then
        echo "{{RED}}Error: Release version must be vN[.N[.N]] (e.g. v1, v0.2, v2.3.4){{NORMAL}}" >&2
        exit 1
    fi
    BODY_FILE="$(mktemp)"
    trap 'rm -f "$BODY_FILE"' EXIT
    gh release view "$rel_version" --json body --jq .body > "$BODY_FILE"

    # indentation is intentional: just dedents recipe bodies, so this EOF
    # lines up at column 0 for bash
    cat >> "$BODY_FILE" <<'EOF'

    ## Verifying the binaries

    Each `ctm-<os>-<arch>` binary is signed keyless with cosign (Sigstore).
    Verify a binary against its bundle:

        cosign verify-blob \
            --bundle ctm-<os>-<arch>.bundle \
            --certificate-oidc-issuer https://token.actions.githubusercontent.com \
            --certificate-identity-regexp '^https://github\.com/chicks-net/ctm/\.github/workflows/release\.yml@.+$' \
            ctm-<os>-<arch>

    Or check it the old-school way:

        cosign verify-blob --bundle ctm-<os>-<arch>.bundle ctm-<os>-<arch>

    SLSA-3 build provenance is attached to the release as `multiple.intoto.jsonl`.
    EOF

    gh release edit "$rel_version" --notes-file "$BODY_FILE"

# post-release smoke test: confirm all expected assets landed on the release
[group('Release')]
release-check $rel_version:
    #!/usr/bin/env bash
    set -euo pipefail

    # '$rel_version' env export is injection-safe; see release-validate for why
    # shellcheck disable=SC2050  # {{release_version_regex}} is a just variable, expanded before shellcheck sees it
    # shellcheck disable=SC2154  # rel_version is exported by just via the '$' parameter prefix
    if [[ ! "$rel_version" =~ {{release_version_regex}} ]]; then
        echo "{{RED}}Error: Release version must be vN[.N[.N]] (e.g. v1, v0.2, v2.3.4){{NORMAL}}" >&2
        exit 1
    fi
    EXPECTED_ASSETS=0
    # shellcheck disable=SC2043,SC1083,SC2034  # {{release_platforms}} is a just variable, expanded before shellcheck sees it
    for platform in {{release_platforms}}; do
        EXPECTED_ASSETS=$((EXPECTED_ASSETS + 4))  # binary, .sig, .pem, .bundle
    done
    EXPECTED_ASSETS=$((EXPECTED_ASSETS + 1))  # multiple.intoto.jsonl from the provenance job
    ACTUAL_ASSETS=$(gh release view "$rel_version" --json assets --jq '.assets | length')
    if [[ "$ACTUAL_ASSETS" -eq "$EXPECTED_ASSETS" ]]; then
        echo "{{GREEN}}Release $rel_version has all $EXPECTED_ASSETS expected assets.{{NORMAL}}"
        exit 0
    fi
    echo "{{RED}}Release $rel_version has $ACTUAL_ASSETS assets, expected $EXPECTED_ASSETS.{{NORMAL}}" >&2
    gh release view "$rel_version" --json assets --jq '.assets[].name'
    exit 1

# report files that need gofmt
[group('Testing/Automation')]
fmt:
    @gofmt -l .
