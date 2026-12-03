#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.
#
# Exercise fetch-qdl.sh resolution; building qdl is not covered.

# shellcheck source=tests/common.sh
. "$(dirname "$0")/common.sh"
new_sandbox

FETCH="$ROOT/fetch-qdl.sh"
ERR="$SANDBOX/err.log"
cd "$SANDBOX" || exit 1

run() { OUTPUT="$("$@" 2> "$ERR")"; }

# Explicit binary: the callers run qdl from another directory.
mkdir -p bin; touch bin/qdl; chmod +x bin/qdl
assert_ok "explicit binary is accepted" run env QCOM_QDL="$SANDBOX/bin/qdl" "$FETCH"
assert_eq "explicit binary is printed" "$SANDBOX/bin/qdl" "$OUTPUT"
assert_ok "relative explicit binary is accepted" run env QCOM_QDL=bin/qdl "$FETCH"
assert_eq "relative explicit binary is made absolute" "$SANDBOX/bin/qdl" "$OUTPUT"
assert_fails "non-executable QCOM_QDL is rejected" run env QCOM_QDL="$SANDBOX/missing" "$FETCH"
assert_grep "error names QCOM_QDL" "QCOM_QDL=" "$ERR"

# Already built.
mkdir -p cache/v9/build; touch cache/v9/build/qdl; chmod +x cache/v9/build/qdl
assert_ok "cached build is found" run env QCOM_QDL_DIR=cache QCOM_QDL_VERSION=v9 "$FETCH"
assert_eq "cached path is absolute" "$SANDBOX/cache/v9/build/qdl" "$OUTPUT"
assert_ok "--dir= and --version= work" run "$FETCH" --dir=cache --version=v9

summary
