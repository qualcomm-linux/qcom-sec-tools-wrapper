#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.

# Break on errors
set -e

# Settings
VERSION="0.1"
KEYS_PATH="OEM-KEYS"
KEYS_ROOT_CERT="qpsa_rootca###.cer"
KEYS_CA_CERT="qpsa_attestca###.cer"
KEYS_CA_KEY="qpsa_attestca###.key"
KEYS_ROOTS_HASH="sha384_roots_hash.txt"
ROOT_CERT_TOTALNUM=1
SIGNING_KEY_INDEX=0
OUT_DIR="./"
ANTI_ROLLBACK_VERSION=0x0
SECTOOL=""
SECURITY_PROFILE=""
FUSE_OEM_HW_ID=""
FUSE_OEM_PRODUCT_ID=""
FUSE_SEC_KEY_DERIVATION_KEY="0x00"
UEFI_KEYS_PATH=""

# Fuses each image blows besides the root certificate hash, the OEM IDs
# and, in sec.elf, the key derivation key.  The fuses differ per SoC: a
# default the security profile does not have is left out with a warning,
# and --basic-fuses / --full-fuses replace a list for a SoC that needs
# other fuses (sectoolsv2 fuse-blower --help --security-profile <profile>
# lists them).
FUSES_BASIC_DEFAULT="\
    --fuse-oem-secure-boot1-pk-hash-in-fuse --fuse-oem-secure-boot1-auth-en \
    --fuse-oem-secure-boot2-pk-hash-in-fuse --fuse-oem-secure-boot2-auth-en \
    --fuse-oem-secure-boot3-pk-hash-in-fuse --fuse-oem-secure-boot3-auth-en"
FUSES_FULL_DEFAULT="${FUSES_BASIC_DEFAULT} \
    --fuse-oem-secure-boot-fec-enable --fuse-wdog-en \
    --fuse-shared-qsee-spiden-disable --fuse-shared-qsee-spniden-disable \
    --fuse-shared-mss-dbgen-disable --fuse-shared-mss-niden-disable \
    --fuse-shared-cp-dbgen-disable --fuse-shared-cp-niden-disable \
    --fuse-shared-ns-dbgen-disable --fuse-shared-ns-niden-disable \
    --fuse-apps-dbgen-disable --fuse-apps-niden-disable \
    --fuse-shared-misc-debug-disable \
    --fuse-eku-enforcement-en \
    --fuse-anti-rollback-feature-en=0xF \
    --fuse-read-permissions-write-disable \
    --fuse-oem-configuration-write-disable \
    --fuse-secondary-key-derivation-key-read-disable \
    --fuse-public-key-hash-0-write-disable \
    --fuse-oem-secure-boot-write-disable \
    --fuse-secondary-key-derivation-key-write-disable --fuse-secondary-key-derivation-key-fec-enable \
    --fuse-fec-enables-write-disable"
FUSES_BASIC=""
FUSES_FULL=""

# Flags
DEBUG=0
# TODO: --force is accepted on the CLI and documented in usage but the
# variable is not yet wired into the file-exists guards; it remains a
# no-op pending implementation. Disable SC2034 until then.
# shellcheck disable=SC2034
FORCE=0
QUIET=0
CREATE_SEC_ELF=0

parse_args()
{
    while [ $# -gt 0 ]
    do
        case $1 in
        --anti-rollback-version)
            if echo "$2" | grep -Eq '^0x?[0-9a-fA-F]+$'; then
                ANTI_ROLLBACK_VERSION=$2
                echo "FLAG: ANTI_ROLLBACK_VERSION: ${ANTI_ROLLBACK_VERSION}"
            else
                echo >&2 "ERROR: ANTI_ROLLBACK_VERSION is not a valid hex number: $2.  Aborting."
                exit 1
            fi
            shift
            shift
            ;;
        --basic-fuses)
            FUSES_BASIC=$2
            echo "FLAG: FUSES_BASIC: ${FUSES_BASIC}"
            shift
            shift
            ;;
        --full-fuses)
            FUSES_FULL=$2
            echo "FLAG: FUSES_FULL: ${FUSES_FULL}"
            shift
            shift
            ;;
        --create-sec-elf)
            CREATE_SEC_ELF=1
            echo "FLAG: Create sec.elf: enabled"
            shift
            ;;
        --debug)
            DEBUG=1
            echo "FLAG: Debug: enabled"
            shift
            ;;
        --force)
            # shellcheck disable=SC2034  # TODO: FORCE is parsed but not yet wired up
            FORCE=1
            echo "FLAG: Force overwrite: enabled"
            shift
            ;;
        --fuse-oem-hw-id)
            if echo "$2" | grep -Eq '^0x?[0-9a-fA-F]+$'; then
                FUSE_OEM_HW_ID=$2
                echo "FLAG: FUSE_OEM_HW_ID: ${FUSE_OEM_HW_ID}"
            else
                echo >&2 "ERROR: FUSE_OEM_HW_ID is not a valid hex number: $2.  Aborting."
                exit 1
            fi
            shift
            shift
            ;;
        --fuse-oem-product-id)
            if echo "$2" | grep -Eq '^0x?[0-9a-fA-F]+$'; then
                FUSE_OEM_PRODUCT_ID=$2
                echo "FLAG: FUSE_OEM_PRODUCT_ID: ${FUSE_OEM_PRODUCT_ID}"
            else
                echo >&2 "ERROR: FUSE_OEM_PRODUCT_ID is not a valid hex number: $2.  Aborting."
                exit 1
            fi
            shift
            shift
            ;;
        --fuse-sec-key-derivation-key)
            if echo "$2" | grep -Eq '^0x?[0-9a-fA-F]+$'; then
                FUSE_SEC_KEY_DERIVATION_KEY=$2
                echo "FLAG: FUSE_SEC_KEY_DERIVATION_KEY: (set)"
            else
                echo >&2 "ERROR: FUSE_SEC_KEY_DERIVATION_KEY is not a valid hex number.  Aborting."
                exit 1
            fi
            shift
            shift
            ;;
        --keys-path)
            KEYS_PATH=$2
            echo "FLAG: KEYS_PATH: ${KEYS_PATH}"
            shift
            shift
            ;;
        --keys-root-cert-filename)
            KEYS_ROOT_CERT=$2
            echo "FLAG: KEYS_ROOT_CERT: ${KEYS_ROOT_CERT}"
            shift
            shift
            ;;
        --keys-ca-cert-filename)
            KEYS_CA_CERT=$2
            echo "FLAG: KEYS_CA_CERT: ${KEYS_CA_CERT}"
            shift
            shift
            ;;
        --keys-ca-key-filename)
            KEYS_CA_KEY=$2
            echo "FLAG: KEYS_CA_KEY: ${KEYS_CA_KEY}"
            shift
            shift
            ;;
        --keys-root-hash-filename)
            KEYS_ROOTS_HASH=$2
            echo "FLAG: KEYS_ROOTS_HASH: ${KEYS_ROOTS_HASH}"
            shift
            shift
            ;;
        --out-dir)
            OUT_DIR=$2
            echo "FLAG: OUT_DIR: ${OUT_DIR}"
            shift
            shift
            ;;
        --quiet)
            QUIET=1
            echo "FLAG: Quiet mode"
            shift
            ;;
        --root-cert-totalnum)
            case $2 in
                1)
                    ROOT_CERT_TOTALNUM=$2
                    echo "FLAG: ROOT_CERT_TOTALNUM: ${ROOT_CERT_TOTALNUM}"
                    ;;
                *)
                    echo >&2 "ERROR: ROOT_CERT_TOTALNUM values can only be 1.  Aborting."
                    exit 1
                    ;;
            esac
            shift
            shift
            ;;
        --sectoolv2)
            SECTOOL=$2
            echo "FLAG: SECTOOL: ${SECTOOL}"
            shift
            shift
            ;;
        --security-profile)
            SECURITY_PROFILE=$2
            echo "FLAG: SECURITY_PROFILE: ${SECURITY_PROFILE}"
            shift
            shift
            ;;
        --signing-key-index)
            case $2 in
                0 | 1 | 2 | 3)
                    SIGNING_KEY_INDEX=$2
                    echo "FLAG: SIGNING_KEY_INDEX: ${SIGNING_KEY_INDEX}"
                    ;;
                *)
                    echo >&2 "ERROR: SIGNING_KEY_INDEX values can be 0,1,2 or 3: $2.  Aborting."
                    exit 1
                    ;;
            esac
            shift
            shift
            ;;
        --uefi-keys-path)
            UEFI_KEYS_PATH=$2
            echo "FLAG: UEFI_KEYS_PATH: ${UEFI_KEYS_PATH}"
            shift
            shift
            ;;
        --version)
            echo "Version: ${VERSION}"
            exit 0
            ;;
        --help)
            echo "Usage parameters:"
            echo "--anti-rollback-version: hex value supplied to 'sectoolsv2 secure-image' --anti-rollback-version param"
            echo "  (default: ${ANTI_ROLLBACK_VERSION})"
            echo "--basic-fuses: fuses basic_sec.elf blows besides the root hash and the OEM IDs, replacing the default list"
            echo "  (default, less what the security profile lacks: $(echo ${FUSES_BASIC_DEFAULT}))"
            echo "--create-sec-elf: generates basic_sec.elf and sec.elf, each with a fuse list (.txt), in the OUT_DIR."
            echo "  Requires --fuse-oem-hw-id and --fuse-oem-product-id"
            echo "--full-fuses: fuses sec.elf blows besides the root hash, the OEM IDs and the key derivation key,"
            echo "  replacing the default list (default, less what the security profile lacks: $(echo ${FUSES_FULL_DEFAULT}))"
            echo "--debug: enables debug logging"
            echo "--force: force overwrite files (dangerous!)"
            echo "--fuse-oem-hw-id: hex value passed to 'sectoolsv2 fuse-blower' --fuse-oem-hw-id param"
            echo "--fuse-oem-product-id: hex value passed to 'sectoolsv2 fuse-blower' --fuse-oem-product-id param"
            echo "--fuse-sec-key-derivation-key: hex value passed to 'sectoolsv2 fuse-blower' --fuse-sec-key-derivation-key param"
            echo "--keys-path: path to keys directory generated by genkeys script (default: ${KEYS_PATH}"
            echo "--keys-root-cert-filename: root cert filename (default: ${KEYS_ROOT_CERT})"
            echo "--keys-ca-cert-filename: ca cert filename (default: ${KEYS_CA_CERT})"
            echo "--keys-ca-key-filename: ca key filename (default: ${KEYS_CA_KEY})"
            echo "--keys-root-hash-filename: roots hash filename (default: ${KEYS_ROOTS_HASH})"
            echo "--out-dir: output directory for signed images (default: ${OUT_DIR})"
            echo "--quiet: disable normal logging"
            echo "--root-cert-totalnum: set # of root certs to use. 1-4 allowed (default: 4)"
            echo "--sectoolv2: path to sectoolv2 binary"
            echo "--security-profile: path to *-security-profile.xml"
            echo "--signing-key-index: which CA key index to use for signing (default: ${SIGNING_KEY_INDEX})"
            echo "--uefi-keys-path: path to UEFI signing keys/certs"
            exit 0
            ;;
        *)
            shift
            ;;
        esac
    done
}

parse_args "$@"

debug_log()
{
    if [ "${DEBUG}" -eq 1 ]; then
        echo "DEBUG: $1"
    fi
}

log()
{
    if [ "${QUIET}" -ne 1 ]; then
        echo "$1"
    fi
}

if [ ! -z "${UEFI_KEYS_PATH}" ]; then
    log "Check for sbsign command"
    command -v sbsign >/dev/null 2>&1 || { echo >&2 "Missing sbsign command.  Aborting."; exit 1; }
    log "> sbsign command found."
fi

[ -z "${SECTOOL}"  ] && { echo >&2 "ERROR: Missing --sectoolv2 parameter.  Aborting."; exit 1; }
[ -z "${SECURITY_PROFILE}"  ] && { echo >&2 "ERROR: Missing --security-profile parameter.  Aborting."; exit 1; }
[ ! -f "${SECURITY_PROFILE}"  ] && { echo >&2 "ERROR: File for security-profile could not be found: ${SECURITY_PROFILE}  Aborting."; exit 1; }
[ ! -d "${KEYS_PATH}"  ] && { echo >&2 "ERROR: Directory for KEYS_PATH is not found: ${KEYS_PATH}.  Use --keys-path to set.  Aborting."; exit 1; }
[ ! -z "${UEFI_KEYS_PATH}" ] && [ ! -d "${UEFI_KEYS_PATH}"  ] && { echo >&2 "ERROR: Directory for UEFI_KEYS_PATH is not found: ${UEFI_KEYS_PATH}.  Use --uefi-keys-path to set.  Aborting."; exit 1; }

# make sure either --create-sec-elf or --uefi-keys-path was used
[ -z "${UEFI_KEYS_PATH}" ] && [ "${CREATE_SEC_ELF}" -ne 1 ] && { echo >&2 "ERROR: Either --create-sec-elf and/or --uefi-keys-path must be used.  Aborting."; exit 1; }

if [ "${CREATE_SEC_ELF}" -eq 1 ]; then
    if [ -z "${FUSE_OEM_HW_ID}" ]; then
        echo >&2 "ERROR: --fuse-oem-hw-id must be set when --create-sec-elf is enabled.  Aborting."
        exit 1
    fi
    if [ -z "${FUSE_OEM_PRODUCT_ID}" ]; then
        echo >&2 "ERROR: --fuse-oem-product-id must be set when --create-sec-elf is enabled.  Aborting."
        exit 1
    fi
    if [ -z "${FUSE_SEC_KEY_DERIVATION_KEY}" ]; then
        echo >&2 "ERROR: --fuse-sec-key-derivation-key must be set when --create-sec-elf is enabled.  Aborting."
        exit 1
    fi
fi

if [ "${SIGNING_KEY_INDEX}" -ge "${ROOT_CERT_TOTALNUM}" ]; then
        echo >&2 "ERROR: --signing-key-index(${SIGNING_KEY_INDEX}) cannot be equal or greater to --root-cert-totalnum(${ROOT_CERT_TOTALNUM}).  Aborting."
        exit 1
fi

log "Check for ${OUT_DIR} directory"
if [ ! -d "${OUT_DIR}" ]; then
    log "> Creating ${OUT_DIR} directory"
    mkdir ${OUT_DIR}
else
    log "> Found ${OUT_DIR} directory"
fi

if [ ! -f "${KEYS_PATH}/${KEYS_ROOTS_HASH}" ]; then
    echo >&2 "ERROR: Cannot find roots hash file: ${KEYS_PATH}/${KEYS_ROOTS_HASH}.  Aborting."
    exit 1
fi
log "Reading the sha384 hash of the root certificate(s)."
ROOT_CERT_HASH="0x$(cat ${KEYS_PATH}/${KEYS_ROOTS_HASH} | cut -d' ' -f2)"
log "> Done"

# Create a list of root certificates
ROOT_CERT_LIST=""
key=0
# Loop through ROOT_CERT_TOTALNUM
while [ "${key}" -lt ${ROOT_CERT_TOTALNUM} ]
do
    KEY_FILENAME=$(echo "${KEYS_PATH}/${KEYS_ROOT_CERT}" | sed "s/###/${key}/g")
    if [ ! -f "${KEY_FILENAME}" ]; then
        echo >&2 "ERROR: Cannot find root certificate: ${KEY_FILENAME}.  Aborting."
        exit 1
    fi
    ROOT_CERT_LIST="${ROOT_CERT_LIST} ${KEY_FILENAME}"
    # increment key counter
    key=$((key + 1))
done

KEYS_CA_KEY_FILENAME=$(echo "${KEYS_PATH}/${KEYS_CA_KEY}" | sed "s/###/${SIGNING_KEY_INDEX}/g")
if [ ! -f "${KEYS_CA_KEY_FILENAME}" ]; then
    echo >&2 "ERROR: Cannot find CA key: ${KEYS_CA_KEY_FILENAME}.  Aborting."
    exit 1
fi

KEYS_CA_CERT_FILENAME=$(echo "${KEYS_PATH}/${KEYS_CA_CERT}" | sed "s/###/${SIGNING_KEY_INDEX}/g")
if [ ! -f "${KEYS_CA_CERT_FILENAME}" ]; then
    echo >&2 "ERROR: Cannot find CA certificate: ${KEYS_CA_CERT_FILENAME}.  Aborting."
    exit 1
fi

VERBOSE=""
if [ "${DEBUG}" -eq 1 ]; then
    VERBOSE="--verbose"
fi

# select_fuses <image> <fuses given on the command line> <default fuses>
# Print the fuses to blow in <image>.  The fuses differ per SoC, so the
# defaults are reduced to what the security profile has; a fuse asked for
# explicitly must exist.
select_fuses()
{
    wanted=$3
    [ -n "$2" ] && wanted=$2
    selected=""
    missing=""
    for fuse in ${wanted}; do
        if echo "${PROFILE_FUSES}" | grep -qx -- "${fuse%%=*}"; then
            selected="${selected} ${fuse}"
        else
            missing="${missing} ${fuse%%=*}"
        fi
    done
    if [ -n "${missing}" ]; then
        if [ -n "$2" ]; then
            echo >&2 "ERROR: ${SECURITY_PROFILE} has no fuse(s):${missing}.  Aborting."
            return 1
        fi
        echo >&2 "WARNING: ${SECURITY_PROFILE} has no fuse(s):${missing}"
        echo >&2 "WARNING: $1 will not blow them; check ${1%.elf}.txt and pass the fuses of this SoC if it needs others."
    fi
    echo "${selected}"
}

# create_sec_elf <image> <secret fuse argument, or ""> <fuse arguments>
create_sec_elf()
{
    image=$1
    secret=$2
    shift 2
    ${SECTOOL} fuse-blower ${VERBOSE} \
        --security-profile ${SECURITY_PROFILE} \
        --fuse-pk-hash-0=${ROOT_CERT_HASH} \
        --fuse-oem-hw-id=${FUSE_OEM_HW_ID} --fuse-oem-product-id=${FUSE_OEM_PRODUCT_ID} \
        "$@" ${secret} \
        ${FUSE_ROOT_TOTAL_NUM} \
        --generate --sign --signing-mode=LOCAL \
        ${ROOT_CERT_COUNT_INDEX} \
        --root-certificate ${ROOT_CERT_LIST} \
        --ca-certificate ${KEYS_CA_CERT_FILENAME} --ca-key ${KEYS_CA_KEY_FILENAME} \
        --outfile ${OUT_DIR}/${image}

    log "> Verifying root hash of ${OUT_DIR}/${image}"
    ${SECTOOL} fuse-blower ${VERBOSE} --verify-root ${ROOT_CERT_HASH} ${OUT_DIR}/${image}
    if [ $? -ne 0 ]; then
        echo >&2 "ERROR: Root hash of ${OUT_DIR}/${image} failed verification.  Aborting."
        exit 1
    fi
    log "> Verified."

    # The fuse list, for checking before the image is programmed.  An
    # inspection of the image prints the secret it carries, so for such an
    # image the list is taken from an unsigned one built without the secret.
    report=${OUT_DIR}/${image%.elf}.txt
    if [ -z "${secret}" ]; then
        ${SECTOOL} fuse-blower ${OUT_DIR}/${image} --security-profile ${SECURITY_PROFILE} --inspect > ${report}
    else
        ${SECTOOL} fuse-blower \
            --security-profile ${SECURITY_PROFILE} \
            --fuse-pk-hash-0=${ROOT_CERT_HASH} \
            --fuse-oem-hw-id=${FUSE_OEM_HW_ID} --fuse-oem-product-id=${FUSE_OEM_PRODUCT_ID} \
            "$@" \
            ${FUSE_ROOT_TOTAL_NUM} \
            --generate --hash \
            --outfile ${OUT_DIR}/${image}.report > /dev/null
        ${SECTOOL} fuse-blower ${OUT_DIR}/${image}.report --security-profile ${SECURITY_PROFILE} --inspect > ${report}
        rm -f ${OUT_DIR}/${image}.report
        {
            echo ""
            echo "Not listed: ${secret%%=*}, which ${image} blows as well.  The list is"
            echo "that of an unsigned image without it, as the value is a secret."
        } >> ${report}
    fi
    log "> Fuse list written to ${report}"
}

# Create basic_sec.elf and sec.elf
# TOOD: Handle more than 1 root key
if [ "${CREATE_SEC_ELF}" -eq 1 ]; then
    FUSE_ROOT_TOTAL_NUM=""
    ROOT_CERT_COUNT_INDEX=""
    if [ "${ROOT_CERT_TOTALNUM}" -gt 1 ]; then
        root_total_num=$((ROOT_CERT_TOTALNUM - 1))
        FUSE_ROOT_TOTAL_NUM="--fuse-root-cert-total-num=0x${root_total_num}"
        ROOT_CERT_COUNT_INDEX="--root-certificate-index ${SIGNING_KEY_INDEX}"
    fi

    # sec.elf carries the key derivation key in the clear: keep the images
    # and their fuse lists to the owner.
    OLD_UMASK=$(umask)
    umask 077

    log "Reading the fuses of ${SECURITY_PROFILE}."
    PROFILE_FUSES=$(${SECTOOL} fuse-blower --help --security-profile ${SECURITY_PROFILE} \
        | grep -o -- '--fuse-[a-z0-9-]*' | sort -u)
    if [ -z "${PROFILE_FUSES}" ]; then
        echo >&2 "ERROR: Could not read the fuses of ${SECURITY_PROFILE} from ${SECTOOL}.  Aborting."
        exit 1
    fi
    for fuse in --fuse-pk-hash-0 --fuse-oem-hw-id --fuse-oem-product-id; do
        if ! echo "${PROFILE_FUSES}" | grep -qx -- "${fuse}"; then
            echo >&2 "ERROR: ${SECURITY_PROFILE} has no ${fuse} fuse; its fuse layout is not supported.  Aborting."
            exit 1
        fi
    done

    BASIC_FUSE_ARGS=$(select_fuses basic_sec.elf "${FUSES_BASIC}" "${FUSES_BASIC_DEFAULT}") || exit 1
    FULL_FUSE_ARGS=$(select_fuses sec.elf "${FUSES_FULL}" "${FUSES_FULL_DEFAULT}") || exit 1
    # A secret, so it is kept out of the log.
    if echo "${PROFILE_FUSES}" | grep -qx -- "--fuse-sec-key-derivation-key"; then
        FUSE_SKDK="--fuse-sec-key-derivation-key=${FUSE_SEC_KEY_DERIVATION_KEY}"
    else
        echo >&2 "WARNING: ${SECURITY_PROFILE} has no --fuse-sec-key-derivation-key fuse; sec.elf will not blow it."
        FUSE_SKDK=""
    fi
    log "> Done"

    log "Creating basic secure boot file (basic_sec.elf) with:${BASIC_FUSE_ARGS}"
    create_sec_elf basic_sec.elf "" ${BASIC_FUSE_ARGS}

    log "Creating complete secure boot file (sec.elf) with:${FULL_FUSE_ARGS}"
    create_sec_elf sec.elf "${FUSE_SKDK}" ${FULL_FUSE_ARGS}
    chmod 600 ${OUT_DIR}/basic_sec.elf ${OUT_DIR}/basic_sec.txt ${OUT_DIR}/sec.elf ${OUT_DIR}/sec.txt
    umask "${OLD_UMASK}"
fi

# Enforce UEFI Secure Boot
if [ ! -z "${UEFI_KEYS_PATH}" ]; then
    log "UEFI: Processing files to enforce secure boot ..."
    # Enroll into the image in OUT_DIR, the one signimages.sh signs.  The
    # enrollment only adds files, so the signed EFI binaries in it stay
    # valid and running it again gives the same result.
    EFI_IMAGE="${OUT_DIR}/efi.bin"
    if [ ! -f "${EFI_IMAGE}" ]; then
        if [ ! -f efi.bin ]; then
            echo >&2 "ERROR: Cannot find ${EFI_IMAGE}.  Aborting."
            exit 1
        fi
        debug_log "> Copying efi.bin to ${OUT_DIR} for modification."
        cp efi.bin "${EFI_IMAGE}"
    fi

    for auth in DB.auth KEK.auth PK.auth; do
        if [ ! -f "${UEFI_KEYS_PATH}/${auth}" ]; then
            echo >&2 "ERROR: Cannot find ${UEFI_KEYS_PATH}/${auth}.  Aborting."
            exit 1
        fi
    done

    mkdir -p ./mnt/

    # modify efi.bin
    debug_log "> Mounting ${EFI_IMAGE} for UEFI Secure Boot Enroll modification"
    sudo mount -t vfat -o loop "${EFI_IMAGE}" ./mnt/
    # Do not leave the image mounted when a step below fails.
    trap 'sudo umount ./mnt; rmdir ./mnt' EXIT

    sudo mkdir -p ./mnt/loader/keys/auto
    log "UEFI: efi.bin: Creating loader.conf with secure-boot-enroll force"
    echo "secure-boot-enroll force" > loader.conf
    echo "secure-boot-enroll-timeout-sec 0" >> loader.conf
    sudo cp loader.conf ./mnt/loader/
    rm loader.conf
    debug_log "> Copy DB.auth and KEK.auth keys to loader/keys/auto"
    sudo cp ${UEFI_KEYS_PATH}/DB.auth ./mnt/loader/keys/auto/db.auth
    sudo cp ${UEFI_KEYS_PATH}/KEK.auth ./mnt/loader/keys/auto
    sudo cp ${UEFI_KEYS_PATH}/PK.auth ./mnt/loader/keys/auto
    debug_log "$(tree ./mnt)"
    debug_log "> Unmount efi.bin"
    sudo umount ./mnt
    trap - EXIT
    sync

    rmdir ./mnt
    log "> Done."
fi
