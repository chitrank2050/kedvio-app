#!/bin/sh
# Checks formatting, lint, shell scripts, Markdown and workflows. With --fix, formats first.
# GitHub runs it in two parts: --swift on a Mac, and --text, which is everything else, on Linux.
set -eu
cd "$(dirname "$0")/.."
export npm_config_ignore_scripts=true
prettier() { npx --yes prettier@latest --log-level warn "$@" .; }

swift=yes text=yes
case ${1:-} in
    --fix)
        xcrun swift-format format -i -r -p Sources Tests scripts Package.swift
        prettier --write
        ;;
    --swift) text=no ;;
    --text) swift=no ;;
    '') ;;
    *)
        printf 'Usage: sh scripts/lint.sh [--fix | --swift | --text]\n' >&2
        exit 2
        ;;
esac

if [ "$swift" = yes ]; then
    xcrun swift-format lint -r -p --strict Sources Tests scripts Package.swift
    swiftlint lint --strict --quiet
fi
if [ "$text" = yes ]; then
    shellcheck scripts/*.sh
    prettier --check
    npx --yes markdownlint-cli@latest --dot --ignore-path .gitignore .
    actionlint
    zizmor --offline --quiet .github/workflows
fi
printf 'All clean.\n'
