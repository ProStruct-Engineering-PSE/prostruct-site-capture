# Everything that runs on Linux. `make test` before every commit.
SWIFT ?= swift

.PHONY: test test-contracts test-validator test-tools test-swift test-server samples schemas xcodeproj expo-preview expo-production

test: test-contracts test-validator test-tools test-swift test-server

test-contracts:
	python3 tools/schema/build_schemas.py --check
	python3 tools/contracts/gen_swift.py --check
	python3 tools/samples/make_samples.py --check
	python3 tools/checklists/sync_checklists.py --check
	python3 tools/contracts/check_standins.py --report

test-validator:
	python3 -m unittest discover -s tools/validator -p 'test_*.py'
	for v in samples/packages/0000000001/*/; do python3 tools/validator/validate_package.py "$$v" --questions samples/site_questions_SAMPLE_v2.json || exit 1; done

test-tools:
	python3 -m unittest discover -s tools/accuracy -p 'test_*.py'
	python3 -m unittest discover -s tools/expo -p 'test_*.py'
	python3 tools/accuracy/compare.py samples/packages/0000000001/V20261218-K7Q2M9XA samples/accuracy/asbuilt_SAMPLE.csv > /dev/null
	python3 -m unittest discover -s tools/plangen_export -p 'test_*.py'
	python3 tools/plangen_export/export.py samples/packages/0000000001/V20261218-K7Q2M9XA --out samples/plangen_export/V20261218-K7Q2M9XA --check
	python3 -m unittest discover -s tools/sheets -p 'test_*.py'
	for v in samples/sheets/*/; do python3 tools/sheets/make_sheets.py "samples/packages/0000000001/$$(basename $$v)" --out "$$v" --check || exit 1; done

test-swift:
	cd ios/Packages/CaptureKit && $(SWIFT) test

test-server:
	@if [ -f server/package.json ]; then cd server && npm test; else echo "server: not started yet"; fi

schemas:
	python3 tools/schema/build_schemas.py
	python3 tools/contracts/gen_swift.py

samples: schemas
	python3 tools/samples/make_samples.py

# Expo builds (docs/EXPO.md). The Xcode project is made fresh first: Expo's command line needs to see it to know this
# is a native app. Apple key settings (EXPO_ASC_*) come from your Terminal, never from a file.
xcodeproj:
	cd ios && xcodegen generate

expo-preview: xcodeproj
	npx eas-cli@latest build --platform ios --profile preview

expo-production: xcodeproj
	npx eas-cli@latest build --platform ios --profile production --auto-submit
