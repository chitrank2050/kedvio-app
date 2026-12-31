#!/bin/sh
# Checks formatting, lint, shell scripts, Markdown and workflows. With --fix, formats first.
set -eu
cd "$(dirname "$0")/.."
export npm_config_ignore_scripts=true
prettier() { npx --yes prettier@latest --log-level warn "$@" .; }

case ${1:-} in
    --fix)
        xcrun swift-format format -i -r -p Sources Tests scripts Package.swift
        prettier --write
        ;;
    '') ;;
    *)
        printf 'Usage: sh scripts/lint.sh [--fix]\n' >&2
        exit 2
        ;;
esac

xcrun swift-format lint -r -p --strict Sources Tests scripts Package.swift
swiftlint lint --strict --quiet
shellcheck scripts/*.sh
prettier --check
npx --yes markdownlint-cli@latest --dot --ignore-path .gitignore .
actionlint
zizmor --offline --quiet .github/workflows
printf 'All clean.\n'
