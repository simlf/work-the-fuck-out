# Everything runs in containers (see docker-compose.yml), except the watch simulator
# (Mac only). `make check` runs every test suite; the pre-push hook runs it too.
DC := docker compose run --rm ciq
NODE := docker compose run --rm node
KEY := .keys/developer_key.der

.PHONY: build demo lab lab-server test test-watch test-program test-backend test-e2e backend-deps check hooks program image clean

build: program $(KEY)
	$(DC) monkeyc -f watch/monkey.jungle -d fr965 -o build/muscu.prg -y $(KEY) -w

# Same app + autopilot that walks through the screens (for simulator screenshots).
demo: program $(KEY)
	$(DC) monkeyc -f watch/demo.jungle -d fr965 -o build/muscu-demo.prg -y $(KEY) -w

# Simulator build whose settings default to `make lab-server` (throwaway e2e tokens): see "Watch sync" in the README.
lab: program $(KEY)
	$(DC) monkeyc -f watch/lab.jungle -d fr965 -o build/muscu-lab.prg -y $(KEY) -w

# Real Worker + local D1 on localhost:8787 for the simulator, seeded with the plan and today's agenda.
lab-server: backend-deps
	docker compose run --rm -p 127.0.0.1:8787:8787 -e LAB_DATE=$$(date +%F) node sh lab.sh

# Everything, in order of speed. Must pass before any push.
check: test-program test-backend test-e2e build test-watch

test: check

# Program compiler (Python).
test-program:
	$(DC) python3 -m unittest discover -s tools

backend-deps:
	$(NODE) npx -y npm@11.6.2 ci --no-audit --no-fund

# Worker API tests (vitest in workerd, local D1) + type check.
test-backend: backend-deps
	$(NODE) npx tsc --noEmit
	$(NODE) npx vitest run

# wtfo CLI against a real local Worker.
test-e2e: backend-deps
	$(NODE) sh e2e.sh

# Use the repo's git hooks (pre-push runs make check).
hooks:
	git config core.hooksPath tools/hooks

# Watch unit tests: compiled in the container, run in the Mac simulator (Linux one crashes on Apple Silicon).
test-watch: program $(KEY)
	$(DC) monkeyc -f watch/test.jungle -d fr965 -o build/muscu-test.prg -y $(KEY) --unit-test
	tools/simtest.sh

program:
	$(DC) python3 tools/build_program.py

image:
	docker compose build

# Signing key, generated once with openssl (Garmin's documented recipe) and never committed.
# Back it up and never regenerate it: a different key = a different app for the watch (data lost).
$(KEY):
	mkdir -p .keys
	openssl genrsa -out .keys/developer_key.pem 4096
	openssl pkcs8 -topk8 -inform PEM -outform DER -in .keys/developer_key.pem -out $@ -nocrypt
	rm .keys/developer_key.pem

clean:
	rm -rf build
