.PHONY: build debug install run portable test smoke offscreen sizes check previews fullscreen

build:
	scripts/build.sh

debug:
	CONFIGURATION=debug scripts/build.sh

install:
	scripts/install.sh

run: build
	open build/TeleOS.app

portable:
	PORTABLE=1 scripts/build.sh

test:
	scripts/test.sh

smoke:
	scripts/smoke.sh

offscreen:
	scripts/smoke.sh --offscreen

sizes:
	scripts/smoke.sh --offscreen --sizes

check:
	scripts/check.sh --quick

previews:
	scripts/check.sh

fullscreen:
	scripts/smoke.sh --fullscreen --quick
