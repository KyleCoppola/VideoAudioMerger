.PHONY: test build app

test:
	swift run VideoAudioMergerCheck

build:
	swift build -c release --product VideoAudioMerger

app:
	bash scripts/package_app.sh
