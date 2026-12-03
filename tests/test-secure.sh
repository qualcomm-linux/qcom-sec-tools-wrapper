#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.
#
# Exercise the fuse selection of secure.sh against a stub sectools whose
# security profile has only some of the default fuses.
# shellcheck disable=SC2016  # the stub body is evaluated by the stub

# shellcheck source=tests/common.sh
. "$(dirname "$0")/common.sh"
new_sandbox

SECURE="$ROOT/secure.sh"
CALLS="$SANDBOX/calls.log"
OUT="$SANDBOX/out.log"
export CALLS
cd "$SANDBOX" || exit 1

# PROFILE_FUSES is what `fuse-blower --help` reports, as usage and details.
cat > sectools <<'STUB'
#!/bin/sh
printf 'sectools %s\n' "$*" >> "$CALLS"
case " $* " in
    *" --help "*)
        for f in $PROFILE_FUSES; do echo "                 [$f]"; done
        for f in $PROFILE_FUSES; do echo "  $f"; echo "      Blows it."; done
        exit 0 ;;
    *" --inspect "*) echo "Efuse Entries:"; exit 0 ;;
esac
while [ $# -gt 0 ]; do [ "$1" = --outfile ] && touch "$2"; shift; done
exit 0
STUB
chmod +x sectools

mkdir keys
touch profile.xml keys/qpsa_rootca0.cer keys/qpsa_attestca0.cer keys/qpsa_attestca0.key
echo "sha384 abcd" > keys/sha384_roots_hash.txt

IDS="--fuse-pk-hash-0 --fuse-oem-hw-id --fuse-oem-product-id"
SB1="--fuse-oem-secure-boot1-pk-hash-in-fuse --fuse-oem-secure-boot1-auth-en"
run_secure() {
    : > "$CALLS"
    rm -rf out
    "$SECURE" --create-sec-elf --sectoolv2 "$SANDBOX/sectools" --keys-path keys \
        --security-profile profile.xml --fuse-oem-hw-id 0x1 --fuse-oem-product-id 0x2 \
        --fuse-sec-key-derivation-key 0x5ec4e7 --out-dir out "$@" > "$OUT" 2>&1
}
generate() { grep -- "--outfile out/$1\$" "$CALLS"; }

# A profile without the secure-boot2/3 and shared debug fuses.
export PROFILE_FUSES="$IDS $SB1 --fuse-wdog-en --fuse-anti-rollback-feature-en --fuse-sec-key-derivation-key --fuse-all-debug-disable"
assert_ok "defaults work on a profile lacking some of them" run_secure
assert_file "basic_sec.elf is created" out/basic_sec.elf
assert_file "sec.elf is created" out/sec.elf
assert_file "basic fuse list is written" out/basic_sec.txt
assert_file "full fuse list is written" out/sec.txt
generate basic_sec.elf > basic.args
generate sec.elf > full.args
assert_grep "basic blows the identity fuses" "--fuse-pk-hash-0=0xabcd --fuse-oem-hw-id=0x1 --fuse-oem-product-id=0x2 " basic.args
assert_grep "basic blows the fuses the profile has" "$SB1 --generate" basic.args
assert_not_grep "basic leaves out missing fuses" "secure-boot2" basic.args
assert_not_grep "basic does not blow the key derivation key" "sec-key-derivation-key" basic.args
assert_grep "full blows the fuses the profile has" "$SB1 --fuse-wdog-en --fuse-anti-rollback-feature-en=0xF --fuse-sec-key-derivation-key=0x5ec4e7 --generate" full.args
assert_not_grep "full leaves out missing fuses" "shared-" full.args
assert_grep "missing default fuses are reported" "WARNING: profile.xml has no fuse(s): .*--fuse-oem-secure-boot2-auth-en" "$OUT"
assert_grep "the warning names the image" "sec.elf will not blow them" "$OUT"
assert_not_grep "the key derivation key is not logged" "5ec4e7" "$OUT"

# sec.elf carries the secret and an inspection prints it: its fuse list
# comes from an unsigned image built without the secret.
grep -- "--hash" "$CALLS" > report.args
assert_grep "the report image has the fuses of sec.elf" "$SB1 --fuse-wdog-en --fuse-anti-rollback-feature-en=0xF --generate --hash --outfile out/sec.elf.report" report.args
assert_not_grep "the report image is built without the secret" "sec-key-derivation-key" report.args
assert_grep "the report image is inspected" "^sectools fuse-blower out/sec.elf.report .*--inspect" "$CALLS"
assert_not_grep "sec.elf itself is not inspected" "^sectools fuse-blower out/sec.elf .*--inspect" "$CALLS"
assert_grep "basic_sec.elf is inspected directly" "^sectools fuse-blower out/basic_sec.elf .*--inspect" "$CALLS"
assert_no_file "the report image is removed" out/sec.elf.report
assert_grep "the report says what it leaves out" "Not listed: --fuse-sec-key-derivation-key" out/sec.txt
assert_not_grep "the report has no secret" "5ec4e7" out/sec.txt
assert_eq "sec.elf is kept to the owner" 600 "$(stat -c %a out/sec.elf)"
assert_eq "sec.txt is kept to the owner" 600 "$(stat -c %a out/sec.txt)"
assert_eq "basic_sec.elf is kept to the owner" 600 "$(stat -c %a out/basic_sec.elf)"

# Lists chosen for the SoC replace the defaults and must exist.
assert_ok "explicit lists are accepted" run_secure --basic-fuses "--fuse-oem-secure-boot1-auth-en" --full-fuses "--fuse-oem-secure-boot1-auth-en --fuse-all-debug-disable"
generate basic_sec.elf > basic.args
generate sec.elf > full.args
assert_grep "basic uses its list" "--fuse-oem-product-id=0x2 --fuse-oem-secure-boot1-auth-en --generate" basic.args
assert_grep "full uses its list" "--fuse-oem-product-id=0x2 --fuse-oem-secure-boot1-auth-en --fuse-all-debug-disable --fuse-sec-key-derivation-key=0x5ec4e7 --generate" full.args
assert_not_grep "no warning for explicit lists" "WARNING" "$OUT"
assert_fails "explicit fuse the profile lacks is rejected" run_secure --full-fuses "--fuse-wdog-en --fuse-shared-misc-debug-disable"
assert_grep "the missing fuse is named" "ERROR: profile.xml has no fuse(s): --fuse-shared-misc-debug-disable" "$OUT"
assert_no_file "no image for a rejected list" out/sec.elf

# Profiles with another fuse layout are refused.
export PROFILE_FUSES="--fuse-oem-hw-id --fuse-oem-product-id --fuse-wdog-en"
assert_fails "profile without pk-hash-0 is rejected" run_secure
assert_grep "unsupported layout is reported" "has no --fuse-pk-hash-0 fuse" "$OUT"
export PROFILE_FUSES=""
assert_fails "unreadable fuse list is rejected" run_secure
assert_grep "unreadable fuse list is reported" "Could not read the fuses" "$OUT"

# UEFI key enrollment, with sudo and the mount replaced by stubs: ./mnt
# stays a plain directory, which "umount" empties.
mkdir bin uefi
cat > bin/sudo <<'STUB'
#!/bin/sh
printf 'sudo %s\n' "$*" >> "$CALLS"
case $1 in
    mount) exit 0 ;;
    umount) find "$2" -mindepth 1 -delete; exit 0 ;;
esac
exec "$@"
STUB
printf '#!/bin/sh\nexit 0\n' > bin/sbsign
chmod +x bin/sudo bin/sbsign
run_enroll() {
    : > "$CALLS"
    rm -rf mnt
    PATH="$SANDBOX/bin:$PATH" "$SECURE" --sectoolv2 "$SANDBOX/sectools" --keys-path keys \
        --security-profile profile.xml --uefi-keys-path uefi --out-dir build > "$OUT" 2>&1
}
mkdir build; touch build/efi.bin uefi/DB.auth uefi/KEK.auth
assert_fails "enrollment without PK.auth fails" run_enroll
assert_grep "the missing key file is named" "Cannot find uefi/PK.auth" "$OUT"
assert_not_grep "nothing is mounted without the key files" "^sudo mount" "$CALLS"

touch uefi/PK.auth
assert_ok "enrollment succeeds" run_enroll
assert_grep "the image in the output directory is mounted" "^sudo mount -t vfat -o loop build/efi.bin ./mnt/" "$CALLS"
assert_eq "the image is unmounted once" 1 "$(grep -c '^sudo umount' "$CALLS")"
assert_no_file "the mount point is removed" mnt

# A step failing after the mount must not leave the image mounted.
cat > bin/sudo <<'STUB'
#!/bin/sh
printf 'sudo %s\n' "$*" >> "$CALLS"
case $1 in
    mount) exit 0 ;;
    umount) find "$2" -mindepth 1 -delete; exit 0 ;;
esac
case "$*" in *PK.auth*) exit 1 ;; esac
exec "$@"
STUB
assert_fails "a failing copy fails the enrollment" run_enroll
assert_eq "the image is unmounted after the failure" 1 "$(grep -c '^sudo umount' "$CALLS")"
assert_no_file "the mount point is removed after the failure" mnt

summary
