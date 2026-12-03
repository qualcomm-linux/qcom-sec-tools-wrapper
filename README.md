# qcom-sec-tools-wrapper

Qualcomm `sectools` wrapper scripts for OEM key generation, image
signing, VIP table creation, fuse-blower generation, capsule assembly
and flashing, driven from a single `Makefile`.

## Quick start

```bash
make config          # create .env from .env.sample, then edit it
make deps            # fetch sectools, the security profile and qdl
make generate-keys   # write ./OEM-KEYS
make sign-build      # stage, sign and VIP-sign QCOM_FLAT_BUILD
make flash           # flash the signed build with qdl
```

`make sign-build` copies `QCOM_FLAT_BUILD` into `QCOM_SIGNED_BUILD`
(default `./signed-build`), signs the copies, then generates and signs
a VIP (Validated Image Programming) digest table under
`QCOM_SIGNED_BUILD/vip-tables` unless `QCOM_VIP_DISABLE` is set.
`make flash` programs that folder with `qdl`, passing the VIP table
and `QCOM_STORAGE` (default `ufs`). It never programs the `secdata`
partition, so it cannot blow fuses; see
[Securing the hardware](#securing-the-hardware) for that.

`.env` is created with mode 0600, as it can hold the FMP key password
and the fuse key derivation secret.

`make help` lists all targets. All `.env` keys are documented in
[`.env.sample`](.env.sample); the most important:

| Variable | Used by | Meaning |
|---|---|---|
| `QCOM_SEC_PROFILE` | sign-build, gen-fuse-blower | profile filename (fetched) or path to a `*_security_profile.xml` |
| `QCOM_ROT_KEYS` | sign-build, gen-fuse-blower | OEM signing keys dir (default `OEM-KEYS`) |
| `QCOM_FLAT_BUILD` | sign-build | directory of images to sign |
| `QCOM_SIGNED_BUILD` | sign-build, flash | output folder for signed images and VIP tables |
| `QCOM_FMP_KEY_PASSWORD` | generate-keys | password for the FMP keys |
| `QCOM_SECTOOLS` | all signing targets | sectools binary; leave empty to auto-fetch |
| `QCOM_QDL` | sign-build (VIP), flash | qdl binary; leave empty to clone and build |
| `QCOM_STORAGE` | sign-build (VIP), flash | `emmc`, `nand`, `nvme`, `spinor` or `ufs` |
| `QCOM_FUSE_STAGE`, `QCOM_ALLOW_FUSING` | flash-fuse-blower | command line only: image to program and the opt-in |
| `QCOM_FUSE_OEM_HW_ID`, `QCOM_FUSE_OEM_PRODUCT_ID`, `QCOM_FUSE_SEC_KEY_DERIVATION_KEY` | gen-fuse-blower | fuse parameters |

## Requirements

### External pieces

* [Qualcomm Security Tools (sectools) v2](https://softwarecenter.qualcomm.com/catalog/item/Qualcomm_Security_Tools):
  `make deps` downloads version `QCOM_SECTOOLS_VERSION` (default
  1.50.0) into `./.sectools/`, picking the `Linux` or `Linux_aarch64`
  build for the host. Set `QCOM_SECTOOLS` to an existing binary to
  skip the download.
* [Security profiles](https://github.com/qualcomm/security-profiles):
  the per-chipset `*_security_profile.xml` consumed by sectools
  (`kodiak`, `lemans`, `monaco`, `talos`, ...). Set
  `QCOM_SEC_PROFILE` to a bare filename to fetch it from that
  repository, or to a path of your own copy. The clone follows the
  `main` branch; set `QCOM_SEC_PROFILES_REV` to a commit to pin it.
* [Hardware boot binaries](https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/):
  the per-SoC boot artefacts the platform image build depends on.
* Image files: the flat build directory produced by your image build
  (typically Yocto's `deploy/images/<machine>.qcomflash/`) with the
  `.mbn`/`.elf` images, `rawprogram*.xml`, `patch*.xml` and
  `prog_firehose_*.elf`. Set `QCOM_FLAT_BUILD` to it.

### Host tooling

* `openssl` >= 1.1.1, `hexdump`, `dtc`, `python3` >= 3.10
* `udisksctl` (udisks2), `realpath` and `sha256sum` (coreutils)
* `sbsign` (UEFI secure boot only)
* `git`, `unzip` and `curl` or `wget` (fetching sectools and profiles)
* `meson`, `ninja`, `pkg-config`, `libusb-1.0`, `libxml-2.0` and
  `libzip` development packages (building qdl)

## Targets

* `make config`: create `.env` from `.env.sample` if missing.
* `make deps`: fetch `sectools`, the security profile and (unless
  `QCOM_VIP_DISABLE`) `qdl` into `./.sectools/`, `./.security-profiles/`
  and `./.qdl/`.
* `make generate-keys`: run `genkeys.sh` to produce the OEM root,
  attestation CA and FMP keys under `./OEM-KEYS/`.
* `make sign-build`: stage, sign and VIP-sign `QCOM_FLAT_BUILD`.
  `QCOM_SIGNED_BUILD` is replaced on every run and must not overlap
  `QCOM_FLAT_BUILD`. The work is done in `QCOM_SIGNED_BUILD.staging`
  and published at the end, so a run that fails leaves the previous
  build and its VIP table in place. A build whose `rawprogram*.xml`
  program the `secdata` partition is refused.
  The VIP table is built for `QCOM_STORAGE` and for
  the VIP image format of the security profile; a profile that wants
  another format than `MBN-V<QCOM_VIP_MBN_VERSION>` is rejected unless
  `QCOM_VIP_DISABLE` is set.
  With `QCOM_UEFI_KEYS` and `QCOM_UEFI_ENROLL` set, `efi.bin` also
  enrolls the UEFI keys on first boot.
* `make flash`: program `QCOM_SIGNED_BUILD` with `qdl`; the Fuse Blower
  images are not part of it. Needs a build completed by `sign-build`,
  and its VIP table unless `QCOM_VIP_DISABLE` is set. It checks every
  `secdata` entry of the build itself and refuses one with an image.
* `make gen-fuse-blower`: generate the Fuse Blower images that blow the
  secure-boot fuses into `QCOM_SIGNED_BUILD/fuse/`, next to the build
  completed by `sign-build`: `basic_sec.elf` (stage `basic`), which
  turns secure boot on, and `sec.elf` (stage `full`), which also closes
  the device. `sec.elf` carries the key derivation key, so the
  directory and its files are readable by the owner only.

  Which fuses an image blows depends on the SoC; there is no list that
  fits all of them. Every image blows the root certificate hash and the
  OEM IDs, and `sec.elf` the key derivation key. The rest is a list per
  image:

  1. `secure.sh` has a default list for each image (see
     `./secure.sh --help`): the secure boot 1-3 authentication fuses
     for `basic`, and for `full` also the debug disable, anti-rollback
     and fuse write protection fuses. These are the fuse names of
     `kodiak` and `lemans`.
  2. `secure.sh` asks sectools which fuses the security profile has
     (`sectools fuse-blower --help --security-profile <profile>`) and
     leaves out the defaults the SoC lacks, with a warning naming them.
     On `monaco` that drops the secure boot 2 and 3 fuses, on `talos`
     the `--fuse-shared-*` debug fuses.
  3. `QCOM_FUSE_BASIC_FUSES` and `QCOM_FUSE_FULL_FUSES` replace the
     list of an image with the fuses chosen for the SoC, from its
     Security Application Note. A fuse named there must exist.

  A fuse that is left out is not replaced by the equivalent the SoC
  uses under another name: on `talos` the default `full` image does not
  disable debug. Check `<image>.txt` next to each image, which lists
  what it blows, before programming it. The list of `sec.elf` leaves
  out the key derivation key. Profiles without a `--fuse-pk-hash-0`
  fuse (`nord`, `sariska`) are not supported.

  Each image gets a `rawprogram_secdata-<stage>.xml` that programs only
  the `secdata` partition, taken from the build's own partition layout,
  and a signed VIP table in `vip-tables-<stage>/`. The `rawprogram*.xml`
  of the build are not modified.
* `make flash-fuse-blower QCOM_FUSE_STAGE=<stage> QCOM_ALLOW_FUSING=1`:
  program one of those images into `secdata`; the fuses are blown on
  the next boot. Both variables are only accepted on the command line.
  It uses the Firehose programmer signed by `sign-build`, so it needs
  that build as well.

  > **WARNING:** blowing fuses is irreversible. Only signed images
  > boot afterwards, so do not run this on development devices.

* `make gen-capsule`: assemble a UEFI capsule. Needs the
  `cbsp-boot-utilities` submodule (`git submodule update --init`).
* `make clean`: remove `signed-build/` and the VIP tables.
* `make deps-clean`: remove the fetched tools and profiles.
* `make test`: run the test suite under `tests/`.

## Fuse identifiers

`gen-fuse-blower` needs three values:

* `QCOM_FUSE_OEM_HW_ID` and `QCOM_FUSE_OEM_PRODUCT_ID` are assigned by
  Qualcomm and published in the Security Application Note for the SoC.
* `QCOM_FUSE_SEC_KEY_DERIVATION_KEY` is an OEM-chosen secret burned
  into the fuses. Treat it like a key and never ship the `0x00`
  placeholder.

## Securing the hardware

```bash
make sign-build
make gen-fuse-blower
make flash
make flash-fuse-blower QCOM_FUSE_STAGE=basic QCOM_ALLOW_FUSING=1
```

Flashing the signed build and blowing the fuses are separate steps:
`make flash` leaves `secdata` alone, and only `flash-fuse-blower` passes
`--allow-fusing` to `qdl`. After the fuse image is programmed, reboot:
the fuses are blown and the SoC only boots the OEM secure-boot chain
established by the signed images.

Use `QCOM_FUSE_STAGE=full` for a production device. `QCOM_SIGNED_BUILD`
can also be flashed with `qdl` directly, from that directory:

```bash
qdl --storage ufs --vip-table-path vip-tables \
    prog_firehose_ddr.elf rawprogram*.xml patch*.xml
qdl --storage ufs --allow-fusing --vip-table-path fuse/vip-tables-basic \
    prog_firehose_ddr.elf fuse/rawprogram_secdata-basic.xml
```

## Running the scripts directly

Each script also works on its own; see `<script> --help`:
`genkeys.sh`, `signimages.sh`, `secure.sh`, `gencapsule.sh`,
`fetch-sectools.sh`, `fetch-security-profile.sh`, `fetch-qdl.sh`,
`xmltool.py`.

A Dockerfile runs `genkeys.sh` without a local OpenSSL:

```bash
docker build -t genkeys:latest .
docker run --rm -it -v $(pwd)/OEM-KEYS:/src/OEM-KEYS genkeys:latest
```

## License

This project is licensed under [The Clear BSD License](LICENSE).
