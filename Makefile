.PHONY: build test lab
build:
	moon build --target native --release
	moon build web --target js --release
	mkdir -p dist
	cp _build/native/release/build/agent/agent.exe dist/openlepus-insight-agent
	cp _build/native/release/build/server/server.exe dist/openlepus-insight-server
	cp _build/native/release/build/bench/bench.exe dist/bench
	cp _build/native/release/build/example/example.exe dist/example
	cp _build/js/release/build/web/web.js web/index.html dist/

test:
	moon check --target native
	moon check web --target js
	moon test --target native
	moon test web --target js

lab: build
	$(CC) -Wall -O2 lab/verify.c -o dist/verify
	cd dist && unshare -Ur ./verify
