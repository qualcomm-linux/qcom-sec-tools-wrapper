# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.
#
# Front-end for the qcom-sec-tools-wrapper scripts, configured via .env
# (see .env.sample).  Run `make config` to create one.

ifneq (,$(wildcard ./.env))
include .env
export
endif

QCOM_ROT_KEYS           ?= OEM-KEYS
QCOM_FMP_KEYS           ?= $(QCOM_ROT_KEYS)/demoCA
QCOM_ROOT_CERT_TOTALNUM ?= 1
QCOM_SIGNING_KEY_INDEX  ?= 0
QCOM_SECTOOLS_VERSION   ?= 1.50.0
QCOM_SECTOOLS_DIR       ?= .sectools
QCOM_SEC_PROFILES_DIR   ?= .security-profiles
QCOM_QDL_VERSION        ?= v2.8
QCOM_QDL_DIR            ?= .qdl
QCOM_SIGNED_BUILD       ?= signed-build
QCOM_VIP_DIR            ?= $(QCOM_SIGNED_BUILD)/vip-tables
QCOM_FIREHOSE           ?= prog_firehose_ddr.elf
QCOM_STORAGE            ?= ufs
QCOM_VIP_MBN_VERSION    ?= 6

SIGN         := ./signimages.sh
SECURE       := ./secure.sh
GENK         := ./genkeys.sh
GENC         := ./gencapsule.sh
FETCH        := ./fetch-sectools.sh
FETCHQDL     := ./fetch-qdl.sh
FETCHPROFILE := ./fetch-security-profile.sh
XMLTOOL      := ./xmltool.py

UEFI_ARG := $(if $(QCOM_UEFI_KEYS),--uefi-keys-path "$(QCOM_UEFI_KEYS)",)

# Signing flags shared by every signimages.sh and secure.sh invocation.
KEY_ARGS = --sectoolv2 "$$SECTOOL" \
	--keys-path "$(QCOM_ROT_KEYS)" \
	--security-profile "$$SECPROFILE" \
	--root-cert-totalnum "$(QCOM_ROOT_CERT_TOTALNUM)" \
	--signing-key-index "$(QCOM_SIGNING_KEY_INDEX)"
SIGN_ARGS = $(KEY_ARGS) --fmp-path "$(QCOM_FMP_KEYS)"

# Shell prelude of the recipes: resolved paths and helpers.
#
# check_outdir NAME DIR: refuse a directory the recipes rm -rf if it is /,
#   holds this checkout, or overlaps QCOM_FLAT_BUILD.  sign-build works in
#   <dir>.staging and publishes the result at the end, so those are
#   checked like the directories themselves.
# need_signed_build: require a build that sign-build has finished, as
#   flashing needs the signed images, the Firehose programmer included.
# vip_sign BUILD DIR FLAGS XMLS: write the signed VIP digest table for
#   XMLS (patterns relative to BUILD) into DIR.  The digests depend on the
#   storage type, so qdl gets the one `make flash` uses.
define sh_init
set -e; \
die() { echo "ERROR: $$*" >&2; exit 1; }; \
within() { case "$$1/" in "$$2"/*) return 0 ;; esac; return 1; }; \
here="$$(realpath -m -- .)"; \
signdir="$$(realpath -m -- "$(QCOM_SIGNED_BUILD)")"; \
vipdir="$$(realpath -m -- "$(QCOM_VIP_DIR)")"; \
flat=""; \
if [ -n "$(QCOM_FLAT_BUILD)" ]; then flat="$$(realpath -m -- "$(QCOM_FLAT_BUILD)")"; fi; \
check_outdir() { \
	[ "$$2" != / ] || die "$$1 must not be /"; \
	! within "$$here" "$$2" || die "$$1 ($$2) holds this checkout; refusing to remove it"; \
	[ -z "$$flat" ] || { ! within "$$2" "$$flat" && ! within "$$flat" "$$2"; } \
		|| die "$$1 ($$2) overlaps QCOM_FLAT_BUILD ($$flat); refusing to remove it"; \
}; \
check_outdirs() { \
	check_outdir QCOM_SIGNED_BUILD "$$signdir"; \
	check_outdir "QCOM_SIGNED_BUILD staging directory" "$$signdir.staging"; \
	check_outdir QCOM_VIP_DIR "$$vipdir"; \
	check_outdir "QCOM_VIP_DIR staging directory" "$$vipdir.staging"; \
	! within "$$signdir" "$$vipdir" || die "QCOM_VIP_DIR ($$vipdir) holds QCOM_SIGNED_BUILD; refusing to remove it"; \
}; \
need_signed_build() { \
	[ -f "$$signdir/.signed-build" ] \
		|| die "$$signdir is not a build completed by 'make sign-build'; run 'make sign-build' first."; \
}; \
vip_sign() { \
	echo "==> Creating VIP table of digests in $$2"; \
	rm -rf "$$2"; mkdir -p "$$2"; \
	( cd "$$1" && "$$QDL" $$3 --dry-run --storage "$(QCOM_STORAGE)" \
		--create-digests="$$2" "$(QCOM_FIREHOSE)" $$4 ); \
	[ -f "$$2/DigestsToSign.bin" ] || die "qdl did not produce $$2/DigestsToSign.bin"; \
	"$$SECTOOL" mbn-tool generate --data "$$2/DigestsToSign.bin" \
		--mbn-version "$(QCOM_VIP_MBN_VERSION)" --outfile "$$2/DigestsToSign.bin.mbn"; \
	echo "==> Signing VIP table"; \
	unsigned="$$(sha256sum < "$$2/DigestsToSign.bin.mbn")"; \
	$(SIGN) $(SIGN_ARGS) --out-dir "$$2"; \
	[ "$$(sha256sum < "$$2/DigestsToSign.bin.mbn")" != "$$unsigned" ] \
		|| die "$$2/DigestsToSign.bin.mbn was not signed (is image id VIP in the security profile?)"; \
}
endef

# The table is wrapped as MBN; reject a profile that wants another format
# before anything is staged.
define vip_check_format
fmt="$$($(XMLTOOL) vip-format "$$SECPROFILE")"; \
if [ -z "$$fmt" ]; then \
	echo "WARNING: $$SECPROFILE declares no VIP image format; using MBN-V$(QCOM_VIP_MBN_VERSION)"; \
elif [ "$$fmt" != "MBN-V$(QCOM_VIP_MBN_VERSION)" ]; then \
	die "$$SECPROFILE wants the VIP table as $$fmt, but it is built as MBN-V$(QCOM_VIP_MBN_VERSION); set QCOM_VIP_MBN_VERSION or QCOM_VIP_DISABLE=1"; \
fi
endef

.DEFAULT_GOAL := help
.PHONY: help config deps deps-clean generate-keys sign-build flash gen-capsule clean

help: ## Show this help
	@echo "qcom-sec-tools-wrapper -- make targets:"
	@grep -hE '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN{FS=":.*?## "}{printf "  %-30s %s\n", $$1, $$2}'
	@echo ""
	@echo "Configuration comes from .env (see .env.sample).  Start with: make config"

# The value is tested by make, so it never has to be quoted for the shell.
guard-%:
	@$(if $(strip $($*)),:,echo "ERROR: required variable $* is not set (set it in .env)"; exit 1)

config: ## Create .env (mode 0600) from .env.sample, if it does not exist yet
	@if [ -f .env ]; then \
		echo ".env already exists; leaving it untouched."; \
	else \
		( umask 077 && cp .env.sample .env ) && \
		echo "Created .env from .env.sample - edit it to set your paths."; \
	fi

deps: ## Fetch sectools, the security profile and (unless QCOM_VIP_DISABLE) qdl
	@SECTOOL="$$($(FETCH))" && echo "sectools: $$SECTOOL"
	@if [ -n "$(QCOM_SEC_PROFILE)" ]; then SECPROFILE="$$($(FETCHPROFILE))" && echo "security profile: $$SECPROFILE"; fi
	@if [ -z "$(QCOM_VIP_DISABLE)" ]; then QDL="$$($(FETCHQDL))" && echo "qdl: $$QDL"; fi

generate-keys: guard-QCOM_FMP_KEY_PASSWORD ## Generate OEM signing + FMP keys into ./OEM-KEYS
	@$(GENK) --fmp-key-password "$$QCOM_FMP_KEY_PASSWORD"

# Everything is done in <dir>.staging and published at the end, so a run
# that fails leaves the previous build and its VIP table as they were.
# The digests do not depend on where the build directory is.
sign-build: guard-QCOM_SEC_PROFILE guard-QCOM_FLAT_BUILD deps ## Stage, sign and (unless QCOM_VIP_DISABLE) VIP-sign a build
	@$(sh_init); \
	check_outdirs; \
	[ -d "$$flat" ] || die "QCOM_FLAT_BUILD ($$flat) is not a directory"; \
	work="$$signdir.staging"; \
	case "$$vipdir/" in \
		"$$signdir"/*) vipwork="$$work$${vipdir#"$$signdir"}" ;; \
		*) vipwork="$$vipdir.staging" ;; \
	esac; \
	SECTOOL="$$($(FETCH))"; \
	SECPROFILE="$$($(FETCHPROFILE))"; \
	if [ -z "$(QCOM_VIP_DISABLE)" ]; then \
		$(vip_check_format); \
		QDL="$$($(FETCHQDL))"; \
	fi; \
	echo "==> Staging build into $$work"; \
	rm -rf "$$work" "$$vipdir.staging"; \
	mkdir -p "$$work"; \
	cp -aL "$$flat/." "$$work"/; \
	rm -f "$$work/.signed-build"; \
	$(XMLTOOL) no-secdata "$$work"/rawprogram*.xml; \
	echo "==> Signing images in $$work"; \
	$(SIGN) $(SIGN_ARGS) --out-dir "$$work" $(UEFI_ARG); \
	if [ -n "$(QCOM_UEFI_KEYS)" ] && [ -n "$(QCOM_UEFI_ENROLL)" ]; then \
		echo "==> Adding UEFI key enrollment to $$work/efi.bin"; \
		$(SECURE) $(KEY_ARGS) --out-dir "$$work" $(UEFI_ARG); \
	fi; \
	if [ -n "$(QCOM_VIP_DISABLE)" ]; then \
		echo "==> QCOM_VIP_DISABLE set; skipping VIP table generation"; \
	else \
		vip_sign "$$work" "$$vipwork" "" "rawprogram*.xml patch*.xml"; \
	fi; \
	touch "$$work/.signed-build"; \
	echo "==> Publishing the signed build as $$signdir"; \
	rm -rf "$$signdir" "$$vipdir"; \
	mv "$$work" "$$signdir"; \
	if [ -d "$$vipdir.staging" ]; then mv "$$vipdir.staging" "$$vipdir"; fi

flash: ## Flash QCOM_SIGNED_BUILD to a connected device via qdl; never programs secdata
	@$(sh_init); \
	need_signed_build; \
	$(XMLTOOL) no-secdata "$$signdir"/rawprogram*.xml; \
	QDL="$$($(FETCHQDL))"; \
	set -- --storage "$(QCOM_STORAGE)"; \
	if [ -n "$(QCOM_VIP_DISABLE)" ]; then \
		echo "==> Flashing $$signdir (storage=$(QCOM_STORAGE)) without VIP table"; \
	else \
		[ -f "$$vipdir/DigestsToSign.bin.mbn" ] \
			|| die "no VIP table in $$vipdir; run 'make sign-build', or set QCOM_VIP_DISABLE=1 to flash without one."; \
		set -- "$$@" "--vip-table-path=$$vipdir"; \
		echo "==> Flashing $$signdir (storage=$(QCOM_STORAGE)) with VIP table $$vipdir"; \
	fi; \
	cd "$$signdir" && "$$QDL" "$$@" "$(QCOM_FIREHOSE)" rawprogram*.xml patch*.xml

gen-capsule: guard-QCOM_ROT_KEYS guard-QCOM_FLAT_BUILD ## Generate a UEFI capsule from the FMP keys (needs the cbsp-boot-utilities submodule)
	$(GENC) --keys-path "$(QCOM_ROT_KEYS)" --out-dir "$(QCOM_FLAT_BUILD)"

deps-clean: ## Remove fetched tools and security profiles
	rm -rf "$(QCOM_SECTOOLS_DIR)" "$(QCOM_QDL_DIR)" "$(QCOM_SEC_PROFILES_DIR)"

clean: ## Remove the staged signed build (QCOM_SIGNED_BUILD and QCOM_VIP_DIR)
	@$(sh_init); \
	check_outdirs; \
	rm -rf "$$signdir" "$$signdir.staging" "$$vipdir" "$$vipdir.staging"
