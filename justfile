test_flags := ""

default:
    @just --list

setup:
    sh scripts/setup.sh

format:
    swift format format --in-place --recursive Sources Tests Package.swift

lint:
    swift format lint --strict --recursive Sources Tests Package.swift

test:
    swift test {{test_flags}}

build:
    scripts/build-app.sh

dmg:
    scripts/build-dmg.sh

check: lint test dmg
    sh scripts/check-package.sh

release version:
    @sh scripts/release.sh {{quote(version)}}
