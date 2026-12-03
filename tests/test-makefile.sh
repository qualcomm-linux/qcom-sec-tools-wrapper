#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.
#
# Exercise the Makefile against stub scripts that log their arguments.
# shellcheck disable=SC2016  # stub bodies are evaluated by the stubs

# shellcheck source=tests/common.sh
. "$(dirname "$0")/common.sh"
new_sandbox

cp "$ROOT/Makefile" "$ROOT/.env.sample" "$ROOT/xmltool.py" "$SANDBOX"/
CALLS="$SANDBOX/calls.log"
OUT="$SANDBOX/out.log"
export CALLS

# stub NAME [BODY]: create a script that logs "NAME args" then runs BODY.
stub() {
    {
        echo '#!/bin/sh'
        printf "printf '%%s %%s\\\\n' '%s' \"\$*\" >> \"\$CALLS\"\n" "$1"
        [ $# -gt 1 ] && echo "$2"
        echo 'exit 0'
    } > "$SANDBOX/$1"
    chmod +x "$SANDBOX/$1"
}

# signimages.sh "signs" a VIP table found in its --out-dir, unless NOSIGN is set.
stub signimages.sh 'while [ $# -gt 0 ]; do if [ "$1" = --out-dir ] && [ -z "${NOSIGN:-}" ] && [ -f "$2/DigestsToSign.bin.mbn" ]; then echo signed >> "$2/DigestsToSign.bin.mbn"; fi; shift; done'
stub genkeys.sh
stub gencapsule.sh
stub secure.sh 'while [ $# -gt 0 ]; do [ "$1" = --out-dir ] && out=$2; [ "$1" = --create-sec-elf ] && sec=1; shift; done; [ -z "${sec:-}" ] || touch "$out/sec.elf" "$out/basic_sec.elf"'
stub sectools 'while [ $# -gt 0 ]; do [ "$1" = --outfile ] && touch "$2"; shift; done'
stub qdl 'for a in "$@"; do case $a in --create-digests=*) d=${a#*=}; mkdir -p "$d"; touch "$d/DigestsToSign.bin";; esac; done'
stub fetch-sectools.sh "echo '$SANDBOX/sectools'"
stub fetch-qdl.sh "echo '$SANDBOX/qdl'"
stub fetch-security-profile.sh "case \$QCOM_SEC_PROFILE in */*) echo \"\$QCOM_SEC_PROFILE\";; *) echo \"$SANDBOX/profiles/\$QCOM_SEC_PROFILE\";; esac"

mkdir -p "$SANDBOX/flat" "$SANDBOX/profiles"
cat > "$SANDBOX/flat/rawprogram0.xml" <<'XML'
<?xml version="1.0" ?>
<data>
  <program label="xbl" filename="xbl.elf" start_sector="6"/>
  <program label="secdata"
           filename="" start_sector="30"/>
  <program label="other" filename="" start_sector="40"/>
</data>
XML
cp "$SANDBOX/flat/rawprogram0.xml" "$SANDBOX/rawprogram0.orig"
profile() { printf '<p><image id="XBL"/><image id="VIP"><image_format>%s</image_format></image></p>\n' "$2" > "$SANDBOX/profiles/$1"; }
echo '<patches/>' > "$SANDBOX/flat/patch0.xml"
touch "$SANDBOX/flat/a.mbn" "$SANDBOX/flat/prog_firehose_ddr.elf"

PROFILE=kodiak_security_profile.xml
profile $PROFILE MBN-V6
profile elf7.xml ELF-V7
SIGNED="$SANDBOX/signed-build"
VIP="$SIGNED/vip-tables"
# sign-build works in a staging directory and publishes it at the end.
WORK="$SIGNED.staging"
WVIP="$WORK/vip-tables"

run_make() {
    : > "$CALLS"
    (cd "$SANDBOX" && make --no-print-directory "$@") > "$OUT" 2>&1
}
calls() { grep "^$1 " "$CALLS"; }
line_of() { grep -n -- "$1" "$CALLS" | head -1 | cut -d: -f1; }

# --- help ---------------------------------------------------------------
assert_ok "help succeeds" run_make help
assert_grep "help lists flash-fuse-blower" "flash-fuse-blower" "$OUT"
assert_grep "default goal is help" "make targets" "$OUT"

# --- guards -------------------------------------------------------------
assert_fails "sign-build without profile fails" run_make sign-build QCOM_FLAT_BUILD="$SANDBOX/flat"
assert_grep "guard names QCOM_SEC_PROFILE" "QCOM_SEC_PROFILE is not set" "$OUT"
assert_fails "sign-build without flat build fails" run_make sign-build QCOM_SEC_PROFILE=$PROFILE
assert_grep "guard names QCOM_FLAT_BUILD" "QCOM_FLAT_BUILD is not set" "$OUT"
assert_fails "gen-fuse-blower without fuse ids fails" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE
assert_grep "guard names QCOM_FUSE_OEM_HW_ID" "QCOM_FUSE_OEM_HW_ID is not set" "$OUT"
assert_fails "generate-keys without password fails" run_make generate-keys
assert_grep "guard names QCOM_FMP_KEY_PASSWORD" "QCOM_FMP_KEY_PASSWORD is not set" "$OUT"

# --- deps ---------------------------------------------------------------
assert_ok "deps succeeds" run_make deps QCOM_SEC_PROFILE=$PROFILE
assert_grep "deps fetches sectools" "^fetch-sectools.sh" "$CALLS"
assert_grep "deps resolves the profile" "^fetch-security-profile.sh" "$CALLS"
assert_grep "deps fetches qdl" "^fetch-qdl.sh" "$CALLS"
assert_ok "deps with VIP disabled succeeds" run_make deps QCOM_VIP_DISABLE=1
assert_not_grep "deps skips qdl when VIP disabled" "^fetch-qdl.sh" "$CALLS"
assert_not_grep "deps skips profile when unset" "^fetch-security-profile.sh" "$CALLS"

# --- sign-build, VIP disabled -------------------------------------------
assert_ok "sign-build (no VIP) succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DISABLE=1
assert_file "build is staged" "$SIGNED/a.mbn"
assert_file "completed build is marked" "$SIGNED/.signed-build"
assert_eq "signimages called once" 1 "$(calls signimages.sh | wc -l)"
assert_grep "signimages gets sectools" "signimages.sh --sectoolv2 $SANDBOX/sectools " "$CALLS"
assert_grep "signimages gets resolved profile" "--security-profile $SANDBOX/profiles/$PROFILE " "$CALLS"
assert_grep "signimages gets keys" "--keys-path OEM-KEYS .*--fmp-path OEM-KEYS/demoCA " "$CALLS"
assert_grep "signimages gets defaults" "--root-cert-totalnum 1 --signing-key-index 0 " "$CALLS"
assert_grep "signimages works in the staging directory" "--out-dir $WORK\$" "$CALLS"
assert_no_file "staging directory is published" "$WORK"
assert_not_grep "no UEFI flag by default" "--uefi-keys-path" "$CALLS"
assert_not_grep "no qdl when VIP disabled" "^qdl " "$CALLS"
assert_grep "VIP skip is reported" "skipping VIP" "$OUT"

# --- sign-build, VIP enabled --------------------------------------------
assert_ok "sign-build (VIP) succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat"
assert_grep "qdl creates digests for the flash storage, without --allow-fusing" "^qdl --dry-run --storage ufs --create-digests=$WVIP prog_firehose_ddr.elf rawprogram0.xml patch0.xml\$" "$CALLS"
assert_grep "sectools wraps the table" "^sectools mbn-tool generate --data $WVIP/DigestsToSign.bin --mbn-version 6 --outfile $WVIP/DigestsToSign.bin.mbn\$" "$CALLS"
assert_eq "signimages called twice" 2 "$(calls signimages.sh | wc -l)"
assert_grep "VIP table is signed" "signimages.sh .*--out-dir $WVIP\$" "$CALLS"
assert_file "VIP table exists" "$VIP/DigestsToSign.bin.mbn"
assert_ok "sign-build honours storage and MBN version" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_STORAGE=emmc QCOM_VIP_MBN_VERSION=6
assert_grep "digests use QCOM_STORAGE" "^qdl --dry-run --storage emmc " "$CALLS"
assert_fails "unsigned VIP table fails sign-build" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" NOSIGN=1
assert_grep "unsigned VIP table is reported" "was not signed" "$OUT"
assert_no_file "failed build is not marked" "$WORK/.signed-build"
assert_file "previous build is kept when signing fails" "$SIGNED/.signed-build"
assert_grep "previous VIP table is kept when signing fails" "signed" "$VIP/DigestsToSign.bin.mbn"
assert_ok "flash still uses the previous build" run_make flash
assert_grep "flash uses the previous VIP table" "--vip-table-path=$VIP " "$CALLS"
mv "$SIGNED/.signed-build" "$SANDBOX/marker"
assert_fails "flash refuses a build that sign-build did not complete" run_make flash QCOM_VIP_DISABLE=1
assert_grep "flash asks for sign-build" "run 'make sign-build' first" "$OUT"
assert_fails "gen-fuse-blower refuses a build that sign-build did not complete" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE QCOM_FUSE_OEM_HW_ID=0x1 QCOM_FUSE_OEM_PRODUCT_ID=0x2 QCOM_FUSE_SEC_KEY_DERIVATION_KEY=0x3
mv "$SANDBOX/marker" "$SIGNED/.signed-build"
assert_ok "sign-build with a VIP table outside the build succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DIR="$SANDBOX/vip-out"
assert_grep "outside VIP table is built in its own staging directory" "--create-digests=$SANDBOX/vip-out.staging " "$CALLS"
assert_file "outside VIP table is published" "$SANDBOX/vip-out/DigestsToSign.bin.mbn"
assert_no_file "outside VIP staging directory is gone" "$SANDBOX/vip-out.staging"

# --- secdata in the main build ------------------------------------------
# qdl only checks the first secdata entry, so every one is checked here.
mkdir "$SANDBOX/fusing"
cp "$SANDBOX/flat/a.mbn" "$SANDBOX/flat/patch0.xml" "$SANDBOX/flat/prog_firehose_ddr.elf" "$SANDBOX/fusing"/
sed 's/label="other" filename=""/label="secdata" filename="sec.elf"/' "$SANDBOX/flat/rawprogram0.xml" > "$SANDBOX/fusing/rawprogram0.xml"
assert_fails "sign-build refuses a build that programs secdata" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/fusing"
assert_grep "the secdata image is reported" "programs secdata with sec.elf" "$OUT"
assert_not_grep "nothing is signed for such a build" "^signimages.sh" "$CALLS"
cp "$SANDBOX/fusing/rawprogram0.xml" "$SIGNED/rawprogram0.xml"
assert_fails "flash refuses a build that programs secdata" run_make flash
assert_grep "flash reports the secdata image" "programs secdata with sec.elf" "$OUT"
assert_not_grep "qdl is not run for such a build" "^qdl " "$CALLS"
assert_fails "profile with a non-MBN VIP format fails" run_make sign-build QCOM_SEC_PROFILE=elf7.xml QCOM_FLAT_BUILD="$SANDBOX/flat"
assert_grep "VIP format is reported" "wants the VIP table as ELF-V7" "$OUT"
assert_not_grep "nothing is signed for an unsupported VIP format" "^signimages.sh" "$CALLS"
assert_ok "non-MBN VIP format is fine with VIP disabled" run_make sign-build QCOM_SEC_PROFILE=elf7.xml QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DISABLE=1

# --- staging safety -----------------------------------------------------
SB="QCOM_SEC_PROFILE=$PROFILE QCOM_VIP_DISABLE=1"
# shellcheck disable=SC2086
assert_fails "signed build equal to flat build is refused" run_make sign-build $SB QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_SIGNED_BUILD="$SANDBOX/flat"
assert_grep "overlap is reported" "overlaps QCOM_FLAT_BUILD" "$OUT"
# shellcheck disable=SC2086
assert_fails "signed build above flat build is refused" run_make sign-build $SB QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_SIGNED_BUILD="$SANDBOX/flat/.."
# shellcheck disable=SC2086
assert_fails "signed build inside flat build is refused" run_make sign-build $SB QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_SIGNED_BUILD="$SANDBOX/flat/out"
ln -s flat "$SANDBOX/flat-link"
# shellcheck disable=SC2086
assert_fails "symlink to flat build is refused" run_make sign-build $SB QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_SIGNED_BUILD="$SANDBOX/flat-link"
mkdir "$SANDBOX/keep.staging"; touch "$SANDBOX/keep.staging/a.mbn"
# shellcheck disable=SC2086
assert_fails "staging directory equal to flat build is refused" run_make sign-build $SB QCOM_SIGNED_BUILD="$SANDBOX/keep" QCOM_FLAT_BUILD="$SANDBOX/keep.staging"
assert_grep "staging overlap is reported" "staging directory .* overlaps QCOM_FLAT_BUILD" "$OUT"
assert_fails "clean refuses a flat build at the staging path" run_make clean QCOM_FLAT_BUILD="$SANDBOX/keep.staging" QCOM_SIGNED_BUILD="$SANDBOX/keep"
assert_file "flat build at the staging path survives clean" "$SANDBOX/keep.staging/a.mbn"
assert_fails "clean refuses a flat build at the VIP staging path" run_make clean QCOM_FLAT_BUILD="$SANDBOX/keep.staging" QCOM_VIP_DIR="$SANDBOX/keep"
assert_file "flat build at the VIP staging path survives clean" "$SANDBOX/keep.staging/a.mbn"
assert_fails "VIP dir equal to flat build is refused" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DIR="$SANDBOX/flat"
assert_fails "VIP dir holding the signed build is refused" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DIR="$SANDBOX"
assert_grep "checkout is protected" "holds this checkout" "$OUT"
assert_fails "clean refuses the flat build" run_make clean QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_SIGNED_BUILD="$SANDBOX/flat"
assert_file "flat build survives" "$SANDBOX/flat/a.mbn"
assert_file "flat build XML survives" "$SANDBOX/flat/rawprogram0.xml"
touch "$SIGNED/previous"
# shellcheck disable=SC2086
assert_fails "missing flat build fails" run_make sign-build $SB QCOM_FLAT_BUILD="$SANDBOX/nope"
assert_file "previous signed build is kept when staging fails" "$SIGNED/previous"

# --- overrides ----------------------------------------------------------
assert_ok "sign-build with UEFI keys succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DISABLE=1 QCOM_UEFI_KEYS=/uefi
assert_grep "UEFI flag is passed" "--uefi-keys-path /uefi" "$CALLS"
assert_not_grep "no UEFI enrollment by default" "^secure.sh" "$CALLS"
assert_ok "sign-build with UEFI enrollment succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_UEFI_KEYS=/uefi QCOM_UEFI_ENROLL=1
assert_grep "enrollment targets the staged build" "^secure.sh .*--out-dir $WORK --uefi-keys-path /uefi\$" "$CALLS"
assert_not_grep "enrollment does not create sec.elf" "create-sec-elf" "$CALLS"
sign_l=$(line_of "^signimages.sh .*--out-dir $SIGNED")
enroll_l=$(line_of "^secure.sh ")
qdl_l=$(line_of "^qdl .*--create-digests")
if [ "$sign_l" -lt "$enroll_l" ] && [ "$enroll_l" -lt "$qdl_l" ]; then
    pass "order: sign, enroll, digests"
else
    fail "order: sign, enroll, digests" "$(cat "$CALLS")"
fi
assert_ok "sign-build with profile path succeeds" run_make sign-build QCOM_SEC_PROFILE=/abs/p.xml QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DISABLE=1
assert_grep "profile path is passed through" "--security-profile /abs/p.xml " "$CALLS"
assert_ok "sign-build with key overrides succeeds" run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat" QCOM_VIP_DISABLE=1 QCOM_ROT_KEYS=/keys QCOM_ROOT_CERT_TOTALNUM=4 QCOM_SIGNING_KEY_INDEX=2
assert_grep "key overrides are passed" "--keys-path /keys --security-profile .* --root-cert-totalnum 4 --signing-key-index 2 --fmp-path /keys/demoCA " "$CALLS"

# --- gen-fuse-blower ----------------------------------------------------
FUSES="QCOM_FUSE_OEM_HW_ID=0x1 QCOM_FUSE_OEM_PRODUCT_ID=0x2 QCOM_FUSE_SEC_KEY_DERIVATION_KEY=0x3"
FUSE="$SIGNED/fuse"
run_make clean
# shellcheck disable=SC2086
assert_fails "gen-fuse-blower without a signed build fails" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE $FUSES
assert_grep "gen-fuse-blower asks for sign-build" "run 'make sign-build' first" "$OUT"
run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat"
# shellcheck disable=SC2086
assert_ok "gen-fuse-blower succeeds" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE QCOM_UEFI_KEYS=/uefi $FUSES
assert_grep "secure.sh creates sec.elf" "^secure.sh --create-sec-elf --sectoolv2 $SANDBOX/sectools " "$CALLS"
assert_grep "secure.sh gets fuse ids" "--fuse-oem-hw-id 0x1 --fuse-oem-product-id 0x2 --fuse-sec-key-derivation-key 0x3 " "$CALLS"
assert_grep "secure.sh gets profile" "--security-profile $SANDBOX/profiles/$PROFILE " "$CALLS"
assert_grep "images go to fuse/" "--out-dir $FUSE\$" "$CALLS"
assert_not_grep "gen-fuse-blower leaves efi.bin alone" "--uefi-keys-path" "$CALLS"
assert_file "sec.elf lands in fuse/" "$FUSE/sec.elf"
assert_file "finished set of images is marked" "$FUSE/.complete"
assert_eq "fuse/ is kept to the owner" 700 "$(stat -c %a "$FUSE")"
assert_eq "sec.elf is kept to the owner" 600 "$(stat -c %a "$FUSE/sec.elf")"
assert_eq "fuse VIP table is kept to the owner" 600 "$(stat -c %a "$FUSE/vip-tables-full/DigestsToSign.bin.mbn")"
assert_no_file "sec.elf stays out of the main build" "$SIGNED/sec.elf"
assert_grep "basic XML programs basic_sec.elf" 'filename="basic_sec.elf"' "$FUSE/rawprogram_secdata-basic.xml"
assert_grep "full XML programs sec.elf" 'filename="sec.elf"' "$FUSE/rawprogram_secdata-full.xml"
assert_grep "XML keeps the secdata geometry" 'label="secdata".*start_sector="30"' "$FUSE/rawprogram_secdata-full.xml"
assert_eq "XML programs secdata only" 1 "$(grep -c '<program' "$FUSE/rawprogram_secdata-full.xml")"
assert_ok "staged rawprogram is not modified" cmp -s "$SIGNED/rawprogram0.xml" "$SANDBOX/rawprogram0.orig"
assert_ok "flat rawprogram is not modified" cmp -s "$SANDBOX/flat/rawprogram0.xml" "$SANDBOX/rawprogram0.orig"
assert_grep "per-stage digests" "^qdl --allow-fusing --dry-run --storage ufs --create-digests=$FUSE/vip-tables-basic prog_firehose_ddr.elf fuse/rawprogram_secdata-basic.xml\$" "$CALLS"
assert_file "basic VIP table" "$FUSE/vip-tables-basic/DigestsToSign.bin.mbn"
assert_file "full VIP table" "$FUSE/vip-tables-full/DigestsToSign.bin.mbn"
assert_file "main VIP table is kept" "$VIP/DigestsToSign.bin.mbn"
assert_not_grep "default fuse lists are left to secure.sh" "--basic-fuses\|--full-fuses" "$CALLS"
# shellcheck disable=SC2086
assert_ok "gen-fuse-blower with fuse lists succeeds" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE $FUSES QCOM_FUSE_BASIC_FUSES="--fuse-a --fuse-b" QCOM_FUSE_FULL_FUSES="--fuse-c=0xF"
assert_grep "fuse lists are passed" "--basic-fuses --fuse-a --fuse-b --full-fuses --fuse-c=0xF --out-dir $FUSE\$" "$CALLS"

sed -i 's/label="secdata"/label="secdata2"/' "$SIGNED/rawprogram0.xml"
# shellcheck disable=SC2086
assert_fails "build without secdata fails" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE $FUSES
assert_grep "missing secdata is reported" "no secdata partition" "$OUT"
assert_no_file "failed generation is not marked" "$FUSE/.complete"
sed -i 's/label="secdata2"/label="secdata"/; s/label="other"/label="secdata"/' "$SIGNED/rawprogram0.xml"
# shellcheck disable=SC2086
assert_fails "build with two secdata entries fails" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE $FUSES
assert_grep "duplicate secdata is reported" "more than one secdata" "$OUT"

# The usual sequence: sign the build, then add the Fuse Blower images.
run_make sign-build QCOM_SEC_PROFILE=$PROFILE QCOM_FLAT_BUILD="$SANDBOX/flat"
assert_no_file "sign-build starts from a build without fuse images" "$FUSE"
# shellcheck disable=SC2086
assert_ok "gen-fuse-blower after sign-build succeeds" run_make gen-fuse-blower QCOM_SEC_PROFILE=$PROFILE $FUSES
assert_ok "staged rawprogram is still not modified" cmp -s "$SIGNED/rawprogram0.xml" "$SANDBOX/rawprogram0.orig"

# --- flash --------------------------------------------------------------
assert_ok "flash with VIP table succeeds" run_make flash
assert_grep "flash passes storage and VIP table" "^qdl --storage ufs --vip-table-path=$VIP prog_firehose_ddr.elf rawprogram0.xml patch0.xml\$" "$CALLS"
assert_not_grep "flash never allows fusing" "--allow-fusing" "$CALLS"
assert_ok "flash ignores QCOM_ALLOW_FUSING" run_make flash QCOM_ALLOW_FUSING=1
assert_not_grep "flash never allows fusing, even when asked" "--allow-fusing" "$CALLS"
assert_ok "flash with VIP disabled succeeds" run_make flash QCOM_VIP_DISABLE=1 QCOM_STORAGE=emmc
assert_grep "flash honours storage" "^qdl --storage emmc prog_firehose_ddr.elf" "$CALLS"
assert_not_grep "flash omits VIP table when disabled" "--vip-table-path" "$CALLS"

# --- flash-fuse-blower --------------------------------------------------
assert_fails "flash-fuse-blower needs a stage" run_make flash-fuse-blower QCOM_ALLOW_FUSING=1
assert_grep "guard names QCOM_FUSE_STAGE" "QCOM_FUSE_STAGE is not set" "$OUT"
assert_fails "flash-fuse-blower rejects an unknown stage" run_make flash-fuse-blower QCOM_FUSE_STAGE=bogus QCOM_ALLOW_FUSING=1
assert_fails "flash-fuse-blower needs QCOM_ALLOW_FUSING" run_make flash-fuse-blower QCOM_FUSE_STAGE=full
assert_grep "refusal explains the opt-in" "cannot be undone" "$OUT"
export QCOM_ALLOW_FUSING=1
assert_fails "QCOM_ALLOW_FUSING from the environment is ignored" run_make flash-fuse-blower QCOM_FUSE_STAGE=full
unset QCOM_ALLOW_FUSING
echo "QCOM_ALLOW_FUSING=1" > "$SANDBOX/.env"
assert_fails "QCOM_ALLOW_FUSING from .env is ignored" run_make flash-fuse-blower QCOM_FUSE_STAGE=full
echo "QCOM_FUSE_STAGE=full" > "$SANDBOX/.env"
assert_fails "QCOM_FUSE_STAGE from .env is ignored" run_make flash-fuse-blower QCOM_ALLOW_FUSING=1
assert_grep "refusal asks for the stage on the command line" "QCOM_FUSE_STAGE=full QCOM_ALLOW_FUSING=1" "$OUT"
rm "$SANDBOX/.env"
export QCOM_FUSE_STAGE=full
assert_fails "QCOM_FUSE_STAGE from the environment is ignored" run_make flash-fuse-blower QCOM_ALLOW_FUSING=1
unset QCOM_FUSE_STAGE
mv "$FUSE/.complete" "$SANDBOX/complete"
assert_fails "flash-fuse-blower refuses images whose generation did not finish" run_make flash-fuse-blower QCOM_FUSE_STAGE=basic QCOM_ALLOW_FUSING=1
assert_grep "flash-fuse-blower asks for gen-fuse-blower" "run 'make gen-fuse-blower' first" "$OUT"
mv "$SANDBOX/complete" "$FUSE/.complete"
assert_not_grep "nothing flashed without opt-in" "^qdl " "$CALLS"
assert_ok "flash-fuse-blower succeeds" run_make flash-fuse-blower QCOM_FUSE_STAGE=basic QCOM_ALLOW_FUSING=1
assert_grep "fuse flash programs only the secdata XML" "^qdl --allow-fusing --storage ufs --vip-table-path=$FUSE/vip-tables-basic prog_firehose_ddr.elf fuse/rawprogram_secdata-basic.xml\$" "$CALLS"
assert_ok "flash-fuse-blower without VIP succeeds" run_make flash-fuse-blower QCOM_FUSE_STAGE=full QCOM_ALLOW_FUSING=1 QCOM_VIP_DISABLE=1
assert_grep "fuse flash without VIP" "^qdl --allow-fusing --storage ufs prog_firehose_ddr.elf fuse/rawprogram_secdata-full.xml\$" "$CALLS"
rm -rf "$FUSE/vip-tables-full"
assert_fails "flash-fuse-blower without its VIP table fails" run_make flash-fuse-blower QCOM_FUSE_STAGE=full QCOM_ALLOW_FUSING=1

rm "$SIGNED/.signed-build"
assert_fails "flash-fuse-blower refuses a build that sign-build did not complete" run_make flash-fuse-blower QCOM_FUSE_STAGE=basic QCOM_ALLOW_FUSING=1
assert_grep "flash-fuse-blower asks for sign-build" "run 'make sign-build' first" "$OUT"
assert_not_grep "nothing flashed from an incomplete build" "^qdl " "$CALLS"
touch "$SIGNED/.signed-build"

rm -rf "$VIP"
assert_fails "flash without VIP table fails" run_make flash
assert_grep "flash reports missing table" "no VIP table" "$OUT"
assert_not_grep "nothing flashed without the table" "^qdl " "$CALLS"

# --- other targets ------------------------------------------------------
assert_ok "generate-keys succeeds" run_make generate-keys QCOM_FMP_KEY_PASSWORD=s3cret
assert_grep "genkeys gets password" "^genkeys.sh --fmp-key-password s3cret\$" "$CALLS"
assert_not_grep "password is not echoed" "s3cret" "$OUT"
assert_ok "password with quotes is accepted" run_make generate-keys QCOM_FMP_KEY_PASSWORD="it's \"quoted\""
assert_grep "quoted password reaches genkeys" "^genkeys.sh --fmp-key-password it's \"quoted\"\$" "$CALLS"
assert_ok "gen-capsule succeeds" run_make gen-capsule QCOM_FLAT_BUILD="$SANDBOX/flat"
assert_grep "gencapsule gets keys and out-dir" "^gencapsule.sh --keys-path OEM-KEYS --out-dir $SANDBOX/flat\$" "$CALLS"

assert_ok "clean succeeds" run_make clean
assert_no_file "clean removes signed build" "$SIGNED"
assert_fails "flash without signed build fails" run_make flash
assert_grep "flash asks for sign-build" "run 'make sign-build' first" "$OUT"

mkdir -p "$SANDBOX/.sectools" "$SANDBOX/.qdl" "$SANDBOX/.security-profiles"
assert_ok "deps-clean succeeds" run_make deps-clean
assert_no_file "deps-clean removes sectools" "$SANDBOX/.sectools"
assert_no_file "deps-clean removes qdl" "$SANDBOX/.qdl"
assert_no_file "deps-clean removes profiles" "$SANDBOX/.security-profiles"

# --- .env ---------------------------------------------------------------
assert_ok "config creates .env" run_make config
assert_file ".env exists" "$SANDBOX/.env"
assert_eq ".env is private" 600 "$(stat -c %a "$SANDBOX/.env")"
assert_ok ".env matches .env.sample" cmp -s "$SANDBOX/.env" "$SANDBOX/.env.sample"
echo "# marker" >> "$SANDBOX/.env"
assert_ok "config again succeeds" run_make config
assert_grep "config keeps existing .env" "already exists" "$OUT"
assert_grep ".env left untouched" "# marker" "$SANDBOX/.env"

cat > "$SANDBOX/.env" <<ENV
QCOM_SEC_PROFILE=$PROFILE
QCOM_FLAT_BUILD=$SANDBOX/flat
QCOM_SIGNED_BUILD=out
QCOM_VIP_DISABLE=1
ENV
assert_ok "sign-build from .env succeeds" run_make sign-build
assert_grep ".env values are used" "--out-dir $SANDBOX/out.staging\$" "$CALLS"
assert_file ".env build is published" "$SANDBOX/out/.signed-build"
assert_ok "command line overrides .env" run_make sign-build QCOM_SIGNED_BUILD=other
assert_grep "override wins" "--out-dir $SANDBOX/other.staging\$" "$CALLS"

summary
