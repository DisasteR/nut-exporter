#!/bin/sh
# Copyright 2026 Benjamin Saiz
# SPDX-License-Identifier: Apache-2.0
#
# Checks that every source file tracked by git carries the SPDX licence header (Go, shell,
# Python, YAML, Dockerfile).
set -eu
fail=0
for f in $(git ls-files -- '*.go' '*.sh' '*.py' '*.yml' 'Dockerfile'); do
	if ! head -5 "$f" | grep -q 'SPDX-License-Identifier: Apache-2.0'; then
		echo "missing licence header: $f" >&2
		fail=1
	fi
done
exit $fail
