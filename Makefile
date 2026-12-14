.PHONY: help test-sync test-regressions audit-i18n build-ios build-mac check-all release-ios release-mac

help:
	@echo "AssetTimeMachine common targets:"
	@echo "  make test-sync        - Run fast (<2s) ATMSync SPM unit tests"
	@echo "  make test-regressions - Run cloud, Time Machine and offline Mac release checks"
	@echo "  make audit-i18n       - Run localization audit across iOS & Mac"
	@echo "  make build-ios        - Validate Release iOS build"
	@echo "  make build-mac        - Validate Release Native Mac build"
	@echo "  make check-all        - Run test-sync + test-regressions + audit-i18n + build-ios + build-mac + git diff --check"
	@echo "  make release-ios      - Publish iOS TestFlight via scripts/release_testflight.sh"
	@echo "  make release-mac      - Publish Native Mac TestFlight via scripts/release_mac_testflight.sh"

test-sync:
	swift test --package-path Packages/ATMSync --scratch-path /tmp/atm-spm-sync-build

test-regressions:
	python3 scripts/test_cloud_logical_deletions.py
	python3 scripts/test_cloud_conflict_review.py
	python3 scripts/test_cloud_inheritance.py
	python3 scripts/test_cloud_user_edits.py
	python3 scripts/test_cloud_merge.py
	python3 scripts/test_time_machine_comparison.py
	python3 scripts/test_mac_testflight_verification.py

audit-i18n:
	python3 scripts/audit_localizations.py

build-ios:
	bash scripts/validate_xcode_build.sh ios

build-mac:
	bash scripts/validate_xcode_build.sh native

check-all: test-sync test-regressions audit-i18n build-ios build-mac
	git diff --check

release-ios:
	bash scripts/release_testflight.sh --no-bump --skip-debug-build --validate-on-upload

release-mac:
	bash scripts/release_mac_testflight.sh
